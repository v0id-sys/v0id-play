// SPDX-License-Identifier: GPL-3.0-or-later
import CryptoKit
import Security
import SwiftUI

@MainActor final class AresLoopback: ObservableObject {
    static let shared = AresLoopback()
    static let wireGuardStore = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!
    @Published private(set) var configuration: URL?
    @Published private(set) var status = "Not checked"
    @Published private(set) var reachable = false
    private let query: [String: Any] = [
        kSecClass as String: kSecClassGenericPassword,
        kSecAttrService as String: "io.v0idsys.ares.local-wireguard",
        kSecAttrAccount as String: "keypair-v1"
    ]

    private func keys() throws -> (Curve25519.KeyAgreement.PrivateKey, Curve25519.KeyAgreement.PrivateKey) {
        var read = query
        read[kSecReturnData as String] = true
        read[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let result = SecItemCopyMatching(read as CFDictionary, &value)
        if result == errSecSuccess, let data = value as? Data, data.count == 64 {
            return (try .init(rawRepresentation: Data(data.prefix(32))),
                    try .init(rawRepresentation: Data(data.suffix(32))))
        }
        guard result == errSecItemNotFound else { throw NSError(domain: "ARES local keychain", code: Int(result)) }
        let server = Curve25519.KeyAgreement.PrivateKey()
        let client = Curve25519.KeyAgreement.PrivateKey()
        var write = query
        write[kSecValueData as String] = server.rawRepresentation + client.rawRepresentation
        write[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let added = SecItemAdd(write as CFDictionary, nil)
        guard added == errSecSuccess else { throw NSError(domain: "ARES local keychain", code: Int(added)) }
        return (server, client)
    }

    @discardableResult func start() -> Bool {
        do {
            let (server, client) = try keys()
            let code = server.rawRepresentation.withUnsafeBytes { priv in
                client.publicKey.rawRepresentation.withUnsafeBytes { peer in
                    ares_wireguard_start(priv.bindMemory(to: UInt8.self).baseAddress,
                                         peer.bindMemory(to: UInt8.self).baseAddress)
                }
            }
            guard code == 0 else { status = "Local responder could not start (\(code))."; reachable = false; return false }
            return true
        } catch {
            status = "Unlock this iPhone and reopen ARES to prepare its local connection."
            reachable = false
            return false
        }
    }

    func exportConfiguration() {
        do {
            let (server, client) = try keys()
            let content = """
            [Interface]
            PrivateKey = \(client.rawRepresentation.base64EncodedString())
            Address = 10.7.0.10/24
            MTU = 1280

            [Peer]
            PublicKey = \(server.publicKey.rawRepresentation.base64EncodedString())
            AllowedIPs = 10.7.0.1/32
            Endpoint = 127.0.0.1:51821
            """
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("ARES-Loopback.conf")
            try Data(content.utf8).write(to: url, options: [.atomic, .completeFileProtection])
            configuration = url
            _ = start()
        } catch { status = "Could not export the local tunnel configuration." }
    }

    private var pending: [(String?) -> Void] = []
    @Published private(set) var checking = false

    func checkRoute(_ completion: @escaping (String?) -> Void = { _ in }) {
        if checking {
            pending.append(completion)
            return
        }
        JITCoordinator.shared.clearPreviousLoopbackFailure()
        reachable = false
        guard start() else {
            completion(status)
            return
        }
        checking = true
        pending.append(completion)
        status = "Checking the VPN route…"
        let deadline = ProcessInfo.processInfo.systemUptime + 6
        Task { @MainActor in
            var failure = LoopbackProbe.routeFailure(LoopbackProbe.route())
            while failure != nil && ProcessInfo.processInfo.systemUptime < deadline {
                try? await Task.sleep(nanoseconds: 250_000_000)
                failure = LoopbackProbe.routeFailure(LoopbackProbe.route())
            }
            reachable = failure == nil
            status = failure ?? "ARES VPN route detected. Enable JIT to connect the debugger."
            let callbacks = pending
            pending.removeAll()
            checking = false
            for callback in callbacks { callback(failure) }
        }
    }
}

struct AresLoopbackSetup: View {
    @ObservedObject private var network = AresLoopback.shared
    @Environment(\.scenePhase) private var phase
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Local WireGuard connection").font(.headline)
            Text("Install WireGuard from the App Store. Export this tunnel, save it to Files if needed, then import it in WireGuard. Turn on ARES-Loopback and return here. Only the debugger address uses this tunnel; your Steam and internet traffic is not redirected.")
                .font(.subheadline).foregroundStyle(.secondary)
            Link("Get WireGuard", destination: AresLoopback.wireGuardStore)
            if let file = network.configuration {
                ShareLink(item: file) { Label("Export ARES-Loopback.conf", systemImage: "square.and.arrow.up") }
            } else {
                Button("Create local tunnel configuration") { network.exportConfiguration() }
            }
            Button("Check VPN route") { network.checkRoute() }.disabled(network.checking)
            Label(network.status, systemImage: network.reachable ? "checkmark.circle.fill" : "info.circle")
                .font(.footnote).foregroundStyle(network.reachable ? Color.green : Color.secondary)
        }
        .buttonStyle(.bordered)
        .onAppear { network.checkRoute() }
        .onChange(of: phase) { _, value in if value == .active { network.checkRoute() } }
    }
}
