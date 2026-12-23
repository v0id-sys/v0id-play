#!/usr/bin/env python3
"""Pin phone-only JIT to the ARES local responder and existing in-process helper."""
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
    s=replace(s,'address.hasPrefix("10.7.")','address == "10.7.0.10"')
    s=replace(s,'another VPN, not LocalDevVPN','another tunnel, not ARES-Loopback')
    s=replace(s,'@Published var enabled = MadeiraConfig.flag("MADEIRA_JIT_SHORTCUT", fallback: false)', '@Published var enabled = false')
    return s
edit('JITNetwork.swift',network)
edit('JITPairing.swift',lambda s:replace(s,'static let hostName = "Madeira"','static let hostName = "ARES"'))
def coordinator(s):
    s=section(s,'        method = UserDefaults.standard.string(forKey: "madeiraJITMethod")','    func refreshPairingStatus()', '''        method = .builtIn
    }

    var resolvedMethod: JITMethod { .builtIn }

    var automaticDescription: String { "ARES automatically uses its built-in debugger." }

''')
    s=section(s,'    private func ensureLoopback(then proceed:', '    private func enableResolved', '''    private func ensureLoopback(then proceed: @escaping (Bool) -> Void, stopped: @escaping (String) -> Void) {
        guard AresLoopback.shared.start() else {
            stopped("ARES could not start its local responder. Reopen ARES and try again.")
            return
        }
        status = "Checking ARES-Loopback…"
        LoopbackProbe.waitUntilReachable(within: 5) { [weak self] probe in
            self?.loopbackAnswered = probe.reachable
            guard probe.reachable else {
                self?.showSetup = true
                stopped("Turn on ARES-Loopback in WireGuard, then return to ARES.")
                return
            }
            proceed(false)
        }
    }

    func connectWithShortcut() { showSetup = true }

''')
    s=section(s,'        switch resolvedMethod {','    func importPairingFile', '''        guard JITPairingFileStore.isImported else {
            let message = "Pair this iPhone in ARES to finish JIT setup."
            error = message
            showSetup = true
            completion(.failure(CoordinatorError.setupRequired(message)))
            return
        }
        enableBuiltIn(completion: completion)
    }

''')
    s=replace(s,'        status = L("Checking LocalDevVPN and the Developer Disk Image…")\n        MadeiraBuiltInJIT.send(.prepare(pairingData: pairing)) { [weak self] result in','''        status = "Checking the local connection and Developer Disk Image…"
        guard AresLoopback.shared.start() else {
            busy = false
            error = "Could not start the ARES local responder."
            return
        }
        LoopbackProbe.waitUntilReachable(within: 5) { [weak self] probe in
            guard let self else { return }
            guard probe.reachable else {
                busy = false
                error = "Connect ARES-Loopback in WireGuard and return."
                return
            }
            MadeiraBuiltInJIT.send(.prepare(pairingData: pairing)) { [weak self] result in''')
    s=replace(s,'    func enableBuiltIn(completion:', '    }\n\n    func enableBuiltIn(completion:')
    # No reachable external debugger or shortcut links.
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
            LabeledContent("Mode", value: "Automatic · built-in debugger")
            LabeledContent("Memory+", value: EntitlementStatus.check().increasedMemory ? "Granted" : "Not granted")
            Button("JIT setup") { coordinator.showSetup = true }
            if onboarding.available { Button("Run setup again") { onboarding.rerun() } }
        }
    }
}

''')
    s=section(s,'                Section {\n                    Picker("Method"','                if coordinator.busy {','''                Section {
                    LabeledContent("Debugger", value: MadeiraBuiltInJIT.isAvailable ? "Built in" : "Helper missing")
                    LabeledContent("Memory+", value: EntitlementStatus.check().increasedMemory ? "Granted" : "Not granted")
                    AresLoopbackSetup()
                }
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
                    Button("Enable JIT") { coordinator.enable() { _ in } }
                        .disabled(coordinator.busy || !coordinator.pairingImported)
                    Button("Reset Developer Disk Image", role: .destructive) { coordinator.resetDDI() }
                        .disabled(coordinator.busy)
                }
''')
    for a,b in [('Connect LocalDevVPN','Connect ARES-Loopback in WireGuard'),('LocalDevVPN is connected','ARES-Loopback is connected'),('Madeira\'s JIT','ARES\'s JIT'),('Madeira\'s pairing','ARES\'s pairing'),('Madeira couldn\'t','ARES couldn\'t'),('Paired in Madeira','Paired in ARES'),('Reinstall Madeira','Reinstall ARES')]:
        s=s.replace(a,b)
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
    for scheme in ['stikdebug','stikjit','localdevvpn']:
        s=s.replace('\t\t<string>'+scheme+'</string>\n','')
    return s
edit('Info.plist',info)
edit('Library.swift',lambda s:s.replace('this signed copy of Madeira','this signed copy of ARES').replace('capability for Madeira','capability for ARES'))
# Source is appended to an existing Xcode member, avoiding a project file membership ambiguity.
edit('JITNetwork.swift',lambda s:s+'\n'+(here/'AresLoopback.swift').read_text())
print("ARES phone-only JIT overlay applied")
