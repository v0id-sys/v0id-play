#!/usr/bin/env python3
"""Use the ARES WireGuard route with the built-in helper or opt-in Stik Mobile / StikDebug."""
from pathlib import Path
import sys
root=Path(sys.argv[1]).resolve()
here=Path(__file__).resolve().parent
base=root/'app/Madeira'
def edit(name, fn):
    p=base/name
    p.write_text(fn(p.read_text()))
def replace(s, old, new):
    assert s.count(old)==1, (old,s.count(old))
    return s.replace(old,new)
def section(s, start, end, new):
    a=s.index(start)
    b=s.index(end,a)
    return s[:a]+new+s[b:]

def network(s):
    s=section(s,'// Getting this device', 'import Darwin', '// ARES checks its WireGuard route before invoking the built-in helper.\n\n')
    s=replace(s,'address.hasPrefix("10.7.")','address == "10.7.0.10"')
    # Checking an unrelated lockdownd socket used to prevent either pairing method
    # from starting. Query the route without sending data. Only the actual helper
    # or StikDebug can decide whether the pairing session succeeds.
    s=section(s,'/// Whether LocalDevVPN', '    struct Route {', """/// ARES only checks the local VPN path. The debugger authenticates the peer.
enum LoopbackProbe {
    static let address = "10.7.0.1"
    static let port: UInt16 = 49152 // Route lookup only. No UDP payload is sent.

""")
    s=replace(s,"LocalDevVPN's own tunnel: a VPN interface whose address is in its 10.7.0.0/16.","Local interface assigned by the exported ARES profile.")
    s=section(s,'    /// Blocks for at most','    static var vpnInterfaceUp:', """
    static func routeFailure(_ path: Route?) -> String? {
        guard let path else {
            return "No local route. Check that WireGuard is still active after changing networks."
        }
        guard path.isVPN else {
            return "The debugger address is outside the VPN. Check ARES-Loopback and Allowed IPs 10.7.0.1/32."
        }
        guard path.isLocalDevVPN else {
            return "Another VPN address is in use. Select ARES-Loopback with address 10.7.0.10."
        }
        return nil
    }

""")
    s=replace(s,'@Published var enabled = MadeiraConfig.flag("MADEIRA_JIT_SHORTCUT", fallback: false)', '@Published var enabled = false')
    return s
edit('JITNetwork.swift',network)
edit('JITPairing.swift',lambda s:replace(s,'static let hostName = "Madeira"','static let hostName = "ARES"'))
def external(s):
    # The availability check and the launch use the same explicitly selected scheme.
    s=section(s, '    /// Check whether StikDebug is installed.', '        guard let bundleID = Bundle.main.bundleIdentifier,', """
    static func canOpen(_ scheme: String) -> Bool {
        guard ["stikmobile", "stikdebug"].contains(scheme),
              let url = URL(string: scheme + "://enable-jit") else { return false }
        return UIApplication.shared.canOpenURL(url)
    }

    static var isAvailable: Bool { canOpen("stikdebug") }

    static func enableJIT(scheme: String = "stikdebug", completion: @escaping (Result<Void, Error>) -> Void) {
        guard ["stikmobile", "stikdebug"].contains(scheme) else {
            completion(.failure(RequestError.invalidRequest))
            return
        }
""")
    s=replace(s,'components.scheme = "stikdebug"','components.scheme = scheme')
    s=s.replace("StikDebug is not installed. Install it, or configure Built-in StikJIT.", "Could not open the selected debugger. Check its installation.")
    s=s.replace("StikDebug did not attach to Madeira within 90 seconds. Check its pairing file and LocalDevVPN, then try again.", "The selected debugger did not attach to ARES in 90 seconds. Check its pairing, VPN and confirmation prompt.")
    s=s.replace("Opening StikDebug to enable JIT...", "Opening the selected debugger…").replace("Failed to open StikDebug. Is it installed?", "Could not open the selected debugger.")
    s=s.replace("Madeira could not create the StikDebug request.", "ARES could not create the debugger request.")
    return s
edit("StikJITHelper.swift",external)

def coordinator(s):
    s=replace(s,"    case stikDebug\n", "    case stikDebug\n    case stikMobile\n")
    s=replace(s,'        case .stikDebug: return "StikDebug"','        case .stikMobile: return "Stik Mobile"\n        case .stikDebug: return "StikDebug"')

    s=section(s,'        method = UserDefaults.standard.string(forKey: "madeiraJITMethod")','    func refreshPairingStatus()', '''        let saved = UserDefaults.standard.string(forKey: "madeiraJITMethod").flatMap(JITMethod.init(rawValue:))
        method = saved == .stikMobile ? .stikMobile : (saved == .stikDebug ? .stikDebug : .builtIn)
    }

    var resolvedMethod: JITMethod { method == .automatic ? .builtIn : method }

    var automaticDescription: String { "ARES automatically uses its built-in debugger." }

''')
    s=section(s,'    /// LocalDevVPN\'s loopback first (', '    private func enableResolved', '''    private var lastLoopbackFailure: String?

    func clearPreviousLoopbackFailure() {
        if let old = lastLoopbackFailure, error == old { error = nil }
        lastLoopbackFailure = nil
    }

    private func ensureLoopback(then proceed: @escaping (Bool) -> Void, stopped: @escaping (String) -> Void) {
        // The selected external app manages its own network and pairing.
        // Preserve the local responder but do not pass it pairing credentials.
        if resolvedMethod != .builtIn {
            let local = AresLoopback.shared
            guard local.start() else { stopped(local.status); return }
            proceed(false)
            return
        }
        status = "Checking ARES-Loopback…"
        AresLoopback.shared.checkRoute { [weak self] failure in
            self?.lastLoopbackFailure = failure
            self?.loopbackAnswered = failure == nil ? nil : false
            if let failure {
                self?.showSetup = true
                stopped(failure)
                return
            }
            proceed(false)
        }
    }

    func connectWithShortcut() { showSetup = true }

''')
    # Never silently change the user's debugger selection.
    s=replace(s, '        case .stikDebug:\n            guard StikJITHelper.isAvailable else {', """        case .stikDebug, .stikMobile:
            let mobile = resolvedMethod == .stikMobile
            let scheme = mobile ? "stikmobile" : "stikdebug"
            let app = resolvedMethod.title
            guard StikJITHelper.canOpen(scheme) else {""")
    s=replace(s,'L("StikDebug is not installed. Install it or choose Built-in StikJIT.")','mobile ? "Install Stik Mobile 3.4.0 build 2 or later as a standalone app, then try again." : "Install StikDebug or choose Stik Mobile."')
    s=replace(s,'L("Waiting for StikDebug…")','"Waiting for " + app + "…"')
    s=replace(s,'L("StikDebug is attached.")','app + " is attached."')
    s=replace(s,'StikJITHelper.enableJIT {','StikJITHelper.enableJIT(scheme: scheme) {')
    s=replace(s,'Pair this device or import its pairing file to finish Built-in StikJIT setup.', 'Pair this iPhone in ARES to finish JIT setup.')
    s=section(s,'        ensureLoopback(then: { [weak self] restoreOnFailure in', '    private var lastLoopbackFailure:', """
        busy = true
        ensureLoopback(then: { [weak self] _ in
            guard let self else { return }
            self.busy = false
            self.status = nil
            self.enableResolved(completion)
        }, stopped: { [weak self] message in
            self?.busy = false
            self?.status = nil
            self?.error = message
            completion(.failure(CoordinatorError.setupRequired(message)))
        })
    }

""")
    s=replace(s,'        status = L("Checking LocalDevVPN and the Developer Disk Image…")\n        MadeiraBuiltInJIT.send(.prepare(pairingData: pairing)) { [weak self] result in','''        status = "Checking the local connection and Developer Disk Image…"
        AresLoopback.shared.checkRoute { [weak self] failure in
            guard let self else { return }
            lastLoopbackFailure = failure
            loopbackAnswered = failure == nil ? nil : false
            if let failure {
                busy = false
                status = nil
                error = failure
                return
            }
            MadeiraBuiltInJIT.send(.prepare(pairingData: pairing)) { [weak self] result in''')
    s=replace(s,'    func enableBuiltIn(completion:', '    }\n\n    func enableBuiltIn(completion:')
    # Keep system shortcuts disabled. External debugging is an explicit choice.
    s=section(s,'enum LocalDevVPN {','/// The fix a JIT connection problem', '''enum LocalDevVPN {
    static let appStore = URL(string: "https://apps.apple.com/app/wireguard/id1441195209")!
    static var isInstalled: Bool { false }
    static var actionTitle: String { "Open ARES JIT setup" }
    @MainActor static func open() { JITCoordinator.shared.showSetup = true }
}

''')
    s=section(s,'    Group {\n        if problem == .pairing {','struct JITSettingsSection: View {','''    Group {
        if problem == .pairing {
            Button("Pair again") { dismiss(); JITCoordinator.shared.showSetup = true }
        }
        Button("Open ARES JIT setup") { dismiss(); JITCoordinator.shared.showSetup = true }
    }
}

''')
    s=section(s,'struct JITSettingsSection: View {','struct JITSetupView: View {','''struct JITSettingsSection: View {
    @ObservedObject private var coordinator = JITCoordinator.shared
    @ObservedObject private var onboarding = OnboardingModel.shared
    var body: some View {
        Section("JIT") {
            LabeledContent("Mode", value: coordinator.resolvedMethod.title)
            LabeledContent("Memory+", value: EntitlementStatus.check().increasedMemory ? "Granted" : "Not granted")
            Button("JIT setup") { coordinator.showSetup = true }
            if onboarding.available { Button("Run setup again") { onboarding.rerun() } }
        }
    }
}

''')
    s=section(s,'                Section {\n                    Picker("Method"','                if coordinator.busy {','''                Section {
                    Picker("Debugger", selection: $coordinator.method) {
                        Text("Built-in").tag(JITMethod.builtIn)
                        Text("Stik Mobile").tag(JITMethod.stikMobile)
                        Text("StikDebug").tag(JITMethod.stikDebug)
                    }
                    .disabled(coordinator.busy)
                    if coordinator.resolvedMethod == .stikMobile {
                        Text("Enable JIT opens Stik Mobile. Confirm the ARES request there. Requires Stik Mobile build 2 or later.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if coordinator.resolvedMethod == .stikDebug {
                        Text("Enable JIT opens StikDebug with the bundled ARES script. StikDebug uses its own pairing.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        LabeledContent("Helper", value: MadeiraBuiltInJIT.isAvailable ? "Installed" : "Missing")
                    }
                    LabeledContent("Memory+", value: EntitlementStatus.check().increasedMemory ? "Granted" : "Not granted")
                    AresLoopbackSetup()
                }
                if coordinator.resolvedMethod == .builtIn {
                Section("Pair this iPhone") {
                    LabeledContent("Pairing", value: pairingLabel)
                    if OnDevicePairing.isSupported {
                        Button("Pair with ARES") { pairing.start() }.disabled(pairing.active)
                        OnDevicePairingPanel()
                    }
                    Button("Import pairing file") { importing = true }
                }
                Section {
                    Button("Check setup") { coordinator.prepareBuiltIn() }
                        .disabled(coordinator.busy || !coordinator.pairingImported)
                    Button("Reset Developer Disk Image", role: .destructive) { coordinator.resetDDI() }
                        .disabled(coordinator.busy)
                }
                }
                Section {
                    Button("Enable JIT") { coordinator.enable() { _ in } }
                        .disabled(coordinator.busy || (coordinator.resolvedMethod == .builtIn && !coordinator.pairingImported))
                }
''')
    for a,b in [('Connect LocalDevVPN','Connect ARES-Loopback in WireGuard'),('LocalDevVPN is connected','ARES-Loopback is connected'),('Madeira\'s JIT','ARES\'s JIT'),('Madeira\'s pairing','ARES\'s pairing'),('Madeira couldn\'t','ARES couldn\'t'),('Paired in Madeira','Paired in ARES'),('Reinstall Madeira','Reinstall ARES')]:
        s=s.replace(a,b)
    s=replace(s,"ARES couldn't reach this device. Connect ARES-Loopback in WireGuard, then try again.", 'The JIT helper could not reach the iPhone service. Check the VPN route or choose Stik Mobile under Debugger.')
    return s
edit('JITSetup.swift',coordinator)
def onboarding(s):
    s=replace(s,'static let revision = 4','static let revision = 5')
    s=replace(s,'case .localDevVPN: return 2','case .localDevVPN: return 2\n            case .jit: return 5')
    s=replace(s,'offerLocalDevVPN = !LocalDevVPN.isInstalled','offerLocalDevVPN = false')
    s=replace(s,'case .localDevVPN: localDevVPNPage','case .localDevVPN: jitPage')
    s=section(s,'    /// LocalDevVPN first, offered only when it was missing:', '    private var signInPage:', '''    private var jitPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            header("Set up automatic JIT", symbol: "bolt.fill")
            AresLoopbackSetup()
            Divider()
            Text("Pair this iPhone").font(.headline)
            Text("Turn on Wi-Fi for the first pairing, enable Developer Mode, tap Pair with ARES in Settings and enter the displayed code. No computer required on supported iOS versions.")
                .font(.subheadline)
            if jit.pairingImported {
                Label("Paired", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            }
            if OnDevicePairing.isSupported {
                primary("Start pairing", symbol: "dot.radiowaves.left.and.right") { pairing.start() }
                    .disabled(pairing.active)
                OnDevicePairingPanel()
            }
            Button("Import pairing file") { importingPairingFile = true }
            if let error = pairingImportError ?? jit.error {
                Label(error, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
            }
            primary("Continue", symbol: "arrow.right") { jit.method = .builtIn; model.next() }
                .disabled(!jit.pairingImported)
            secondary("Set up later") { model.next() }
        }
    }

''')
    # Apply user-visible branding without renaming upstream code identifiers.
    for a,b in [('New in Madeira','New in ARES'),('Welcome to Madeira','Welcome to ARES'),('Madeira runs Windows','ARES runs Windows'),('Madeira has something','ARES has something'),('Choose how Madeira enables JIT.','Set up automatic JIT with WireGuard.'),('Sign in to Steam in Madeira.','Sign in to Steam in ARES.'),('Madeira Dock','ARES Dock'),('Madeira hands','ARES hands'),('Madeira keeps','ARES keeps'),('which Madeira downloads','which ARES downloads'),('Madeira is','ARES is'),('Madeira can','ARES can'),('Madeira will','ARES will'),('Madeira runs','ARES runs'),('Madeira downloads','ARES downloads'),("Madeira's drive_c","ARES's drive_c")]: s=s.replace(a,b)
    return s
edit('Onboarding.swift',onboarding)
def app(s):
    s=replace(s,'JITNetworkShortcut.shared.restoreLeftover()   // also starts its network path monitor','_ = AresLoopback.shared.start()')
    return replace(s,'if JITNetworkShortcut.shared.handle(url) || GameSetupInbox.shared.handle(url) { return }','if GameSetupInbox.shared.handle(url) { return }')
edit('MadeiraApp.swift',app)
def info(s):
    s=replace(s,'<string>stikdebug</string>','<string>stikdebug</string>\n\t\t<string>stikmobile</string>')
    for scheme in ['stikjit','localdevvpn']:
        s=s.replace('\t\t<string>'+scheme+'</string>\n','')
    return s
edit('Info.plist',info)
edit('Library.swift',lambda s:s.replace('this signed copy of Madeira','this signed copy of ARES').replace('capability for Madeira','capability for ARES'))
# Source is appended to an existing Xcode member, avoiding a project file membership ambiguity.
edit('JITNetwork.swift',lambda s:s+'\n'+(here/'AresLoopback.swift').read_text())
print("ARES phone-only JIT overlay applied")
