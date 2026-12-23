import Foundation
import SwiftUI
import CryptoKit

/// This layer downloads only the official public Valve installer. It never
/// asks for, reads, persists or forwards Steam account credentials.
private final class ValveInstallerRedirects: NSObject, URLSessionTaskDelegate {
    static func allowed(_ url: URL?) -> Bool {
        guard let url, url.scheme?.lowercased() == "https", url.port == nil || url.port == 443,
              url.user == nil, url.password == nil,
              url.path == "/client/installer/SteamSetup.exe",
              let host = url.host?.lowercased() else { return false }
        return ["cdn.fastly.steamstatic.com", "cdn.akamai.steamstatic.com",
                "cdn.cloudflare.steamstatic.com", "media.steampowered.com"].contains(host)
    }
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(Self.allowed(request.url) ? request : nil)
    }
}

enum SteamProvisionError: LocalizedError {
    case unexpectedResponse, fileTooLarge, invalidInstaller
    var errorDescription: String? {
        switch self {
        case .unexpectedResponse: return "Valve did not return an expected HTTPS installer response."
        case .fileTooLarge: return "Installer exceeded the 32 MiB download limit."
        case .invalidInstaller: return "Downloaded file did not have a recognized Windows executable header."
        }
    }
}

@MainActor final class SteamProvisioning: ObservableObject {
    @Published private(set) var saved = false
    @Published private(set) var sha256: String?
    @Published private(set) var busy = false
    @Published var failure: String?
    private var job: Task<Void, Never>?
    private let target: URL
    init() {
        target = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("v0idPlay/Valve/SteamSetup.exe")
        refresh()
    }

    func fetch() {
        guard !busy else { return }
        busy = true; failure = nil
        let location = target
        job = Task { [weak self] in
            defer { self?.busy = false; self?.job = nil }
            do {
                // Ephemeral client: explicit vendor allowlist, no cookies, no credentials, no caching.
                let config = URLSessionConfiguration.ephemeral
                config.httpCookieStorage = nil
                config.httpShouldSetCookies = false
                config.urlCache = nil
                config.urlCredentialStorage = nil
                config.timeoutIntervalForRequest = 30
                config.timeoutIntervalForResource = 180
                let redirects = ValveInstallerRedirects()
                let session = URLSession(configuration: config, delegate: redirects, delegateQueue: nil)
                defer { session.finishTasksAndInvalidate() }
                let url = URL(string: "https://cdn.fastly.steamstatic.com/client/installer/SteamSetup.exe")!
                let (bytes, response) = try await session.bytes(from: url)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      ValveInstallerRedirects.allowed(http.url) else { throw SteamProvisionError.unexpectedResponse }
                let limit = 32 * 1024 * 1024
                guard response.expectedContentLength <= Int64(limit) else { throw SteamProvisionError.fileTooLarge }
                var data = Data()
                if response.expectedContentLength > 0 { data.reserveCapacity(Int(response.expectedContentLength)) }
                for try await byte in bytes {
                    if data.count >= limit { throw SteamProvisionError.fileTooLarge }
                    data.append(byte)
                    if data.count % 65536 == 0 { try Task.checkCancellation() }
                }
                try Task.checkCancellation()
                guard Self.hasPEHeader(data) else { throw SteamProvisionError.invalidInstaller }
                try FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: location, options: .atomic)
                self?.refresh()
            } catch is CancellationError { }
            catch { if !Task.isCancelled { self?.failure = error.localizedDescription } }
        }
    }
    func cancel() { job?.cancel() }
    func remove() {
        guard !busy else { return }
        do { try FileManager.default.removeItem(at: target); refresh() }
        catch { failure = error.localizedDescription }
    }
    private func refresh() {
        let props = try? target.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
        guard props?.isRegularFile == true, let size = props?.fileSize, size > 0, size <= 32 * 1024 * 1024,
              let data = try? Data(contentsOf: target, options: .mappedIfSafe),
              Self.hasPEHeader(data) else { saved = false; sha256 = nil; return }
        saved = true
        sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
    static func hasPEHeader(_ data: Data) -> Bool {
        guard data.count >= 64, data[0] == 0x4d, data[1] == 0x5a else { return false }
        let off = Int(data[60]) | (Int(data[61]) << 8) | (Int(data[62]) << 16) | (Int(data[63]) << 24)
        guard off >= 64, off <= data.count - 24 else { return false }
        return data[off] == 0x50 && data[off+1] == 0x45 && data[off+2] == 0 && data[off+3] == 0
    }
}

struct SteamScreen: View {
    @StateObject private var provisioner = SteamProvisioning()
    @State private var confirmRemoval = false
    var body: some View {
        NavigationStack {
            List {
                Section("Steam account") {
                    Label("Sign-in not supported yet", systemImage: "lock")
                    Text("The original guest runtime cannot run the Windows Steam client at this milestone. No custom password form or Steam token storage is present.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Link("Open official Steam website", destination: URL(string: "https://store.steampowered.com/")!)
                }
                Section("Official Windows client") {
                    Label(provisioner.saved ? "Installer saved" : "Installer not downloaded",
                          systemImage: provisioner.saved ? "checkmark.circle" : "arrow.down.circle")
                    if let hash = provisioner.sha256 {
                        Text("Local SHA-256").font(.caption)
                        Text(hash).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                    if provisioner.busy {
                        HStack { ProgressView(); Text("Downloading directly from Valve…") }
                        Button("Cancel download", role: .cancel) { provisioner.cancel() }
                    } else {
                        Button(provisioner.saved ? "Refresh official installer" : "Download official installer") { provisioner.fetch() }
                        if provisioner.saved { Button("Remove local installer", role: .destructive) { confirmRemoval = true } }
                    }
                    Text("HTTPS download and executable-header check only. Authenticode signature validation and installer execution are not implemented. The displayed hash identifies the downloaded bytes; it is not independent publisher verification.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Local execution") {
                    Label("Steam client not runnable", systemImage: "cpu")
                    Text("Next prerequisites: x86/WoW64, Windows process and library loading, Win32 UI, networking and graphics compatibility. This is local execution research, not Steam Link.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }.navigationTitle("Steam")
            .alert("Steam installer", isPresented: Binding(get: { provisioner.failure != nil }, set: { if !$0 { provisioner.failure = nil } })) {
                Button("OK") { provisioner.failure = nil }
            } message: { Text(provisioner.failure ?? "") }
            .confirmationDialog("Remove downloaded installer?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                Button("Remove", role: .destructive) { provisioner.remove() }
            }
        }
    }
}
