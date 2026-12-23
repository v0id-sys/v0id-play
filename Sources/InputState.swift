import SwiftUI
import GameController
import Combine

struct PadState: Equatable, Sendable {
    var lx: Float = 0, ly: Float = 0, rx: Float = 0, ry: Float = 0
    var lt: Float = 0, rt: Float = 0
    var buttons: Set<String> = []
    private func dominant(_ a: Float, _ b: Float) -> Float { abs(a) >= abs(b) ? a : b }
    func merged(with other: Self) -> Self {
        .init(lx: dominant(lx, other.lx), ly: dominant(ly, other.ly),
              rx: dominant(rx, other.rx), ry: dominant(ry, other.ry),
              lt: max(lt, other.lt), rt: max(rt, other.rt),
              buttons: buttons.union(other.buttons))
    }
}

/// Native input snapshots feed the experimental XInputGetState guest bridge.
/// Full HID, keyboard/mouse and commercial game compatibility are not implemented.
@MainActor final class InputHub: ObservableObject {
    @Published private(set) var controllers: [String] = []
    @Published private(set) var physical = PadState()
    @Published var touch = PadState()
    var combined: PadState { touch.merged(with: physical) }
    private var timer: AnyCancellable?
    private var events: [AnyCancellable] = []
    private var chosen: GCController?

    init() {
        refresh()
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            events.append(NotificationCenter.default.publisher(for: name)
                .receive(on: RunLoop.main)
                .sink { [weak self] _ in Task { @MainActor in self?.refresh() } })
        }
        timer = Timer.publish(every: 1.0 / 30.0, on: .main, in: .common).autoconnect()
            .sink { [weak self] _ in Task { @MainActor in self?.sample() } }
    }

    func refresh() {
        let available = GCController.controllers().filter { $0.extendedGamepad != nil || $0.microGamepad != nil }
        let names = available.map { $0.vendorName ?? "Game controller" }
        if names != controllers { controllers = names }
        if let selected = chosen, available.contains(where: { $0 === selected }) {
            // Preserve player one when another device connects.
        } else { chosen = available.first; physical = PadState() }
        sample()
    }

    func sample() {
        guard let controller = chosen else { if physical != PadState() { physical = PadState() }; return }
        var s = PadState()
        if let p = controller.extendedGamepad {
            s.lx = p.leftThumbstick.xAxis.value; s.ly = p.leftThumbstick.yAxis.value
            s.rx = p.rightThumbstick.xAxis.value; s.ry = p.rightThumbstick.yAxis.value
            s.lt = p.leftTrigger.value; s.rt = p.rightTrigger.value
            let buttons: [(String, GCControllerButtonInput?)] = [
                ("A", p.buttonA), ("B", p.buttonB), ("X", p.buttonX), ("Y", p.buttonY),
                ("LB", p.leftShoulder), ("RB", p.rightShoulder),
                ("LS", p.leftThumbstickButton), ("RS", p.rightThumbstickButton),
                ("UP", p.dpad.up), ("DOWN", p.dpad.down), ("LEFT", p.dpad.left), ("RIGHT", p.dpad.right),
                ("MENU", p.buttonMenu), ("VIEW", p.buttonOptions)
            ]
            for (label, button) in buttons where button?.isPressed == true { s.buttons.insert(label) }
        } else if let p = controller.microGamepad {
            s.lx = p.dpad.xAxis.value; s.ly = p.dpad.yAxis.value
            if p.buttonA.isPressed { s.buttons.insert("A") }
            if p.buttonX.isPressed { s.buttons.insert("X") }
        }
        if physical != s { physical = s }
    }

    func setButton(_ id: String, pressed: Bool) {
        if id == "LT" { touch.lt = pressed ? 1 : 0 }
        else if id == "RT" { touch.rt = pressed ? 1 : 0 }
        else if pressed { touch.buttons.insert(id) } else { touch.buttons.remove(id) }
    }
    func setStick(right: Bool, x: Float, y: Float) {
        if right { touch.rx = x; touch.ry = y } else { touch.lx = x; touch.ly = y }
    }
    func releaseTouch() { touch = PadState() }
}
