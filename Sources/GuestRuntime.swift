import Foundation
import CoreGraphics
import Combine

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

/// Runs a real PE guest in small cooperative windows on the main actor.
/// Never executes arbitrary native pointers; the interpreter marshals only
/// the explicitly supported Windows APIs.
@MainActor final class LiveGuestSession: ObservableObject {
    @Published private(set) var image: CGImage?
    @Published private(set) var status = "Not running"
    @Published private(set) var running = false
    private var handle: OpaquePointer?
    private var timeoutSlices = 0
    private var epoch = ProcessInfo.processInfo.systemUptime
    private let width = Int(VP_SCREEN_WIDTH), height = Int(VP_SCREEN_HEIGHT)
    private var pixels = [UInt32](repeating: 0xff000000, count: Int(VP_SCREEN_WIDTH * VP_SCREEN_HEIGHT))

    deinit { if let handle { vp_session_destroy(handle) } }

    func start(url: URL?, requestedMiB: Double) {
        stop()
        image = nil
        let headroom = Int(vp_available_bytes() / 1_048_576)
        let maxMiB = min(128, Int(requestedMiB), headroom - 384)
        guard maxMiB > 0 else { status = "Not enough memory headroom"; return }
        var result = VPGuestResult()
        if let url {
            do {
                let props = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                guard props.isRegularFile == true, let fileSize = props.fileSize,
                      fileSize > 0, fileSize <= 64 * 1024 * 1024,
                      headroom > 384 + (fileSize + 1_048_575) / 1_048_576
                else { throw GuestRuntimeError.oversizedFile }
                let budget = min(maxMiB, headroom - 384 - (fileSize + 1_048_575) / 1_048_576)
                let data = try Data(contentsOf: url, options: .mappedIfSafe)
                guard data.count <= 64 * 1024 * 1024 else { throw GuestRuntimeError.oversizedFile }
                handle = data.withUnsafeBytes {
                    vp_session_create($0.bindMemory(to: UInt8.self).baseAddress, $0.count,
                                      UInt32(budget * 1_048_576), &result)
                }
            } catch { status = error.localizedDescription; return }
        } else {
            handle = vp_session_demo(UInt32(maxMiB * 1_048_576), &result)
        }
        guard handle != nil else {
            status = String(cString: vp_guest_status_name(result.status))
            return
        }
        epoch = ProcessInfo.processInfo.systemUptime
        timeoutSlices = 0
        running = true
        status = "Local x64 guest running"
    }

    func tick(_ pad: PadState, assistDPad: Bool) {
        guard running, let handle else { return }
        // Windows XInput gamepad packet, never host keyboard/network events.
        let map: [String: UInt16] = ["UP":1,"DOWN":2,"LEFT":4,"RIGHT":8,
                                     "MENU":16,"VIEW":32,"LS":64,"RS":128,
                                     "LB":256,"RB":512,"A":4096,"B":8192,"X":16384,"Y":32768]
        var buttons: UInt16 = 0
        for button in pad.buttons { buttons |= map[button] ?? 0 }
        if assistDPad {
            if pad.lx < -0.5 { buttons |= 4 }; if pad.lx > 0.5 { buttons |= 8 }
            if pad.ly < -0.5 { buttons |= 2 }; if pad.ly > 0.5 { buttons |= 1 }
        }
        func axis(_ v: Float) -> Int16 {
            guard v.isFinite else { return 0 }
            return Int16((max(-1, min(1, v)) * 32767).rounded())
        }
        func trigger(_ v: Float) -> UInt8 {
            guard v.isFinite else { return 0 }
            return UInt8((max(0, min(1, v)) * 255).rounded())
        }
        let input = VPGuestPad(buttons: buttons, lt: trigger(pad.lt), rt: trigger(pad.rt),
                               lx: axis(pad.lx), ly: axis(pad.ly), rx: axis(pad.rx), ry: axis(pad.ry))
        let millis = UInt32(truncatingIfNeeded: UInt64(max(0, ProcessInfo.processInfo.systemUptime - epoch) * 1000))
        vp_session_input(handle, input, millis)
        let result = vp_session_step(handle, 20_000)
        // Cooperative CPU slice; abandon a non-yielding guest after 120 ticks.
        if result.status == 6 { timeoutSlices += 1 }
        else { timeoutSlices = 0 }
        if result.status != 7 && result.status != 6 || timeoutSlices >= 120 {
            status = String(cString: vp_guest_status_name(result.status)) + " · RVA 0x" + String(result.fault_rva, radix: 16)
            if timeoutSlices >= 120 { status = "Guest stopped: exceeded continuous CPU budget" }
            running = false
        }
        let count = pixels.withUnsafeMutableBufferPointer {
            vp_session_frame(handle, $0.baseAddress, $0.count)
        }
        if count == pixels.count {
            let bytes = pixels.withUnsafeBytes { Data($0) }
            if let provider = CGDataProvider(data: bytes as CFData) {
                image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                                bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
            }
        }
        if !running { vp_session_destroy(handle); self.handle = nil }
    }

    func stop() {
        if let handle { vp_session_destroy(handle); self.handle = nil }
        running = false
        status = "Stopped"
    }
}
