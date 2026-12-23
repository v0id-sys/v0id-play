"""Validate the generated ARES app and test its actual Swift route policy on macOS."""
import plistlib, sys, tempfile, subprocess
from pathlib import Path
src = Path(sys.argv[1]) / 'app/Madeira'
net = (src/'JITNetwork.swift').read_text()
setup = (src/'JITSetup.swift').read_text()
assert '62078' not in net
assert 'LoopbackProbe.waitUntilReachable' not in setup
assert 'StikJITHelper.enableJIT' in setup and 'MadeiraBuiltInJIT.send' in setup
assert 'Picker("Debugger"' in setup
assert 'stikdebug' in plistlib.loads((src/'Info.plist').read_bytes())['LSApplicationQueriesSchemes']
assert 'AllowedIPs = 10.7.0.1/32' in net and 'Endpoint = 127.0.0.1:51821' in net
assert setup.count('AresLoopback.shared.checkRoute') == 2
preflight = setup.split('private func ensureLoopback', 1)[1].split('func connectWithShortcut', 1)[0]
assert preflight.index('if resolvedMethod != .builtIn') < preflight.index('local.start()') < preflight.index('proceed(false)') < preflight.index('checkRoute')
assert 'guard JITPairingFileStore.isImported' in setup
helper = (src/'StikJITHelper.swift').read_text()
assert 'stikmobile' in plistlib.loads((src/'Info.plist').read_bytes())['LSApplicationQueriesSchemes']
assert 'Text("Stik Mobile").tag(JITMethod.stikMobile)' in setup
assert 'let scheme = mobile ? "stikmobile" : "stikdebug"' in setup
assert 'StikJITHelper.canOpen(scheme)' in setup and 'StikJITHelper.enableJIT(scheme: scheme)' in setup
assert 'components.scheme = scheme' in helper
swift = ('enum Policy {\n' + net[net.index('    struct Route {'):net.index('    private static func target()')]
         + net[net.index('    static func routeFailure'):net.index('    static var vpnInterfaceUp:')] + '''
}
precondition(Policy.routeFailure(nil) != nil)
for bad in ["en0", "pdp_ip0", "lo0", "?"] {
    precondition(Policy.routeFailure(.init(interface: bad, address: "10.7.0.10")) != nil)
}
precondition(Policy.routeFailure(.init(interface: "utun2", address: "10.7.0.11")) != nil)
precondition(Policy.routeFailure(.init(interface: "utun3", address: "10.7.0.10")) == nil)
print("ARES route checks passed")
''')
request = helper[helper.index('        var components = URLComponents()'):helper.index('        guard let url = components.url else')]
swift += """
import Foundation
for scheme in ["stikmobile", "stikdebug"] {
    let bundleID = "io.v0idsys.play"
    let scriptData = Data([251, 255, 61, 254])
""" + request + """
    let decoded = URLComponents(url: components.url!, resolvingAgainstBaseURL: false)!
    precondition(decoded.scheme == scheme && decoded.host == "enable-jit")
    let fields = Dictionary(uniqueKeysWithValues: decoded.queryItems!.map { ($0.name, $0.value!) })
    precondition(fields.count == 3 && fields["bundle-id"] == bundleID && fields["pid"] == String(getpid()))
    precondition(Data(base64Encoded: fields["script-data"]!) == scriptData)
}
print("Both debugger URL requests passed")
"""
if sys.platform == 'darwin':
    with tempfile.TemporaryDirectory() as folder:
        test = Path(folder)/'RoutePolicy.swift'
        test.write_text(swift)
        subprocess.run(['xcrun','swift',str(test)], check=True)
print("Generated source and method checks passed")
