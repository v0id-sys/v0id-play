import Foundation
import SwiftUI

struct LocalGame: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    let name: String
    let executablePaths: [String]
    let architectures: [String]
    let added: Date
}

enum PEInspector {
    static func architecture(of url: URL) -> String {
        guard let file = try? FileHandle(forReadingFrom: url) else { return "Unreadable" }
        defer { try? file.close() }
        do {
            guard let dos = try file.read(upToCount: 64), dos.count == 64,
                  dos[0] == 0x4D, dos[1] == 0x5A else { return "Not a Windows PE" }
            let offset = UInt64(dos[60]) | UInt64(dos[61]) << 8 | UInt64(dos[62]) << 16 | UInt64(dos[63]) << 24
            guard offset >= 64, offset < 32 * 1024 * 1024 else { return "Invalid header" }
            try file.seek(toOffset: offset)
            guard let pe = try file.read(upToCount: 6), pe.count == 6,
                  Array(pe.prefix(4)) == [0x50, 0x45, 0, 0] else { return "Invalid PE" }
            switch UInt16(pe[4]) | UInt16(pe[5]) << 8 {
            case 0x014c: return "Windows x86"
            case 0x8664: return "Windows x64"
            case 0xaa64: return "Windows ARM64"
            case 0xa641: return "Windows ARM64EC"
            default: return "Unsupported architecture"
            }
        } catch { return "Unreadable" }
    }
}

enum ImportFailure: LocalizedError {
    case noExecutable, unsupportedFile
    var errorDescription: String? {
        switch self {
        case .noExecutable: return "The folder does not contain a recognized Windows executable."
        case .unsupportedFile: return "Choose a Windows .exe or its complete game folder."
        }
    }
}

@MainActor final class GameStore: ObservableObject {
    @Published private(set) var games: [LocalGame] = []
    @Published var importing = false
    @Published var error: String?
    private let root: URL
    private var manifest: URL { root.appendingPathComponent("library.json") }
    init() {
        root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("v0idPlay", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            if FileManager.default.fileExists(atPath: manifest.path) {
                games = try JSONDecoder().decode([LocalGame].self, from: Data(contentsOf: manifest))
            }
        } catch { self.error = "Unable to open library: \(error.localizedDescription)" }
    }

    func add(_ source: URL) async {
        guard !importing else { return }
        importing = true
        defer { importing = false }
        let id = UUID(), destination = root.appendingPathComponent(id.uuidString, isDirectory: true)
        let rootURL = root
        do {
            // Copy on a worker so Files imports do not block touch/controller UI.
            let result = try await Task.detached(priority: .userInitiated) {
                try Self.copyAndInspect(source: source, destination: destination, id: id)
            }.value
            var proposed = games; proposed.append(result)
            do {
                try JSONEncoder().encode(proposed).write(to: rootURL.appendingPathComponent("library.json"), options: .atomic)
                games = proposed
            } catch {
                try? FileManager.default.removeItem(at: destination)
                throw error
            }
        } catch { self.error = error.localizedDescription }
    }

    nonisolated private static func copyAndInspect(source: URL, destination: URL, id: UUID) throws -> LocalGame {
        let accessing = source.startAccessingSecurityScopedResource()
        defer { if accessing { source.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: source.path, isDirectory: &isDir) else { throw ImportFailure.unsupportedFile }
        guard isDir.boolValue || source.pathExtension.lowercased() == "exe" else { throw ImportFailure.unsupportedFile }
        let content = destination.appendingPathComponent("content", isDirectory: true)
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
            if isDir.boolValue { try fm.copyItem(at: source, to: content) }
            else {
                try fm.createDirectory(at: content, withIntermediateDirectories: true)
                try fm.copyItem(at: source, to: content.appendingPathComponent(source.lastPathComponent))
            }
            let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
            let walk = fm.enumerator(at: content, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])
            var candidates: [(String, String)] = []
            while let file = walk?.nextObject() as? URL {
                let props = try file.resourceValues(forKeys: Set(keys))
                if props.isSymbolicLink == true { walk?.skipDescendants(); continue }
                guard props.isRegularFile == true, file.pathExtension.lowercased() == "exe" else { continue }
                let arch = PEInspector.architecture(of: file)
                guard arch.hasPrefix("Windows ") else { continue }
                let prefix = content.standardizedFileURL.path + "/"
                let full = file.standardizedFileURL.path
                guard full.hasPrefix(prefix) else { continue }
                candidates.append((String(full.dropFirst(prefix.count)), arch))
            }
            guard !candidates.isEmpty else { throw ImportFailure.noExecutable }
            candidates.sort { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
            return LocalGame(id: id, name: isDir.boolValue ? source.lastPathComponent : source.deletingPathExtension().lastPathComponent,
                             executablePaths: candidates.map { $0.0 }, architectures: candidates.map { $0.1 }, added: Date())
        } catch {
            try? fm.removeItem(at: destination)
            throw error
        }
    }

    func executableURL(_ game: LocalGame, index: Int) throws -> URL {
        guard games.contains(where: { $0.id == game.id }), game.executablePaths.indices.contains(index) else {
            throw GuestRuntimeError.invalidPath
        }
        let base = root.appendingPathComponent(game.id.uuidString).appendingPathComponent("content")
            .resolvingSymlinksInPath().standardizedFileURL
        let candidate = base.appendingPathComponent(game.executablePaths[index])
            .resolvingSymlinksInPath().standardizedFileURL
        guard candidate.path.hasPrefix(base.path + "/") else { throw GuestRuntimeError.invalidPath }
        return candidate
    }

    func remove(_ game: LocalGame) {
        let updated = games.filter { $0.id != game.id }
        do {
            try JSONEncoder().encode(updated).write(to: manifest, options: .atomic)
            games = updated
            do { try FileManager.default.removeItem(at: root.appendingPathComponent(game.id.uuidString)) }
            catch { self.error = "Library updated, but copied game files could not be removed: \(error.localizedDescription)" }
        } catch { self.error = error.localizedDescription }
    }
}
