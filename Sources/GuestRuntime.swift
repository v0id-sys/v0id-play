import Foundation

struct GuestRunReport: Sendable {
    let status: UInt32
    let message: String
    let exitCode: UInt32
    let instructions: UInt64
    let faultRVA: UInt32
    let mappedMiB: Double
    init(_ r: VPGuestResult) {
        status = r.status
        message = String(cString: vp_guest_status_name(r.status))
        exitCode = r.exit_code
        instructions = r.instructions
        faultRVA = r.fault_rva
        mappedMiB = Double(r.image_bytes) / 1_048_576
    }
}
enum GuestRuntimeError: LocalizedError {
    case insufficientMemory, oversizedFile, invalidPath
    var errorDescription: String? {
        switch self {
        case .insufficientMemory: return "Not enough iOS-reported headroom for a safe experimental run."
        case .oversizedFile: return "This initial interpreter accepts executable files up to 64 MiB."
        case .invalidPath: return "The executable does not resolve to an imported game file."
        }
    }
}
enum GuestRuntime {
    // The early interpreter has no full Windows address space. It enforces its real
    // image allocation limit independently of the saved future game-RAM preference.
    static func run(_ url: URL, requestedMiB: Double) async throws -> GuestRunReport {
        try await Task.detached(priority: .userInitiated) {
            let props = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
            guard props.isRegularFile == true, let size = props.fileSize, size > 0 else { throw GuestRuntimeError.invalidPath }
            guard size <= 64 * 1024 * 1024 else { throw GuestRuntimeError.oversizedFile }
            let available = Int(vp_available_bytes() / 1_048_576)
            let reserved = 384 + (size + 1_048_575) / 1_048_576
            guard available > reserved else { throw GuestRuntimeError.insufficientMemory }
            let capMiB = min(128, min(Int(requestedMiB), available - reserved))
            guard capMiB > 0 else { throw GuestRuntimeError.insufficientMemory }
            let bytes = try Data(contentsOf: url, options: .mappedIfSafe)
            guard bytes.count <= 64 * 1024 * 1024 else { throw GuestRuntimeError.oversizedFile }
            return bytes.withUnsafeBytes {
                GuestRunReport(vp_guest_run($0.bindMemory(to: UInt8.self).baseAddress, $0.count,
                                            UInt32(capMiB * 1_048_576), 1_000_000))
            }
        }.value
    }

    static func selfTest() -> GuestRunReport { GuestRunReport(vp_guest_self_test()) }
}
