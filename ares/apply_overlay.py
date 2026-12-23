#!/usr/bin/env python3
"""Apply an auditable ARES overlay to the exact pinned upstream source."""
from pathlib import Path
import sys, subprocess, struct, zlib

HERE = Path(__file__).resolve().parent
ROOT = Path(sys.argv[1]).resolve()
PIN = "fbad430410b4075192166172447c859714726de9"
def change(path, before, after, count=1):
    p = ROOT/path
    s = p.read_text()
    n = s.count(before)
    if n != count:
        raise SystemExit(f"{path}: expected {count} matching anchors, found {n}")
    p.write_text(s.replace(before, after))
def append(path, source):
    p=ROOT/path
    p.write_text(p.read_text()+"\n"+(HERE/source).read_text())
if "--fixture" not in sys.argv and subprocess.check_output(["git","-C",str(ROOT),"rev-parse","HEAD"],text=True).strip()!=PIN:
    raise SystemExit("Unreviewed upstream checkout")
base="app/Madeira/"
project="app/Madeira.xcodeproj/project.pbxproj"
change(project,"MADEIRA_BUNDLE_IDENTIFIER = com.willfaust.madeora;","MADEIRA_BUNDLE_IDENTIFIER = io.v0idsys.play;",2)
change(project,"MARKETING_VERSION = 0.2.0;","MARKETING_VERSION = 1.0.0;",4)
change(base+"Info.plist","<key>CFBundleDisplayName</key>\n\t<string>Madeira</string>","<key>CFBundleDisplayName</key>\n\t<string>ARES</string>")
change(base+"Info.plist","<string>Madeira uses the local network","<string>ARES uses the local network")
change(base+"Info.plist","<key>MadeiraSigningAccountVersion</key>\n\t<integer>1</integer>","")
change(base+"MadeiraApp.swift","        if SigningRefresh.enabled { SigningAccountStore.takeIn() }","        // ARES never imports installer Apple-account credentials.")
change(base+"MadeiraApp.swift","                    ClaudeHelp.install()                          // the fixes guide beside madeira-log.txt (ClaudeHelp.swift)","                    // No automatic log-sharing guide in ARES.")
change(base+"MadeiraApp.swift","            ContentView()","            ContentView()\n                .tint(Color(red: 0.96, green: 0.28, blue: 0.17))\n                .preferredColorScheme(.dark)")
change(base+"SigningRefresh.swift",'nonisolated static var enabled: Bool { MadeiraConfig.flag("MADEIRA_SIGNING_REFRESH", fallback: false) }','nonisolated static var enabled: Bool { false }')
auth=base+"SwiftSteam/Auth/SteamAuthAPI.swift"
p=ROOT/auth
s=p.read_text()
start=s.index('        let baseURL =')
end=s.index('        if http.statusCode == 429', start)
p.write_text(s[:start]+"        let (data, http) = try await AresAuthTransport.request(method, body: body, verb: httpMethod)\n"+s[end:])
append(auth,"AresAuthTransport.swift")
qr=base+"SwiftSteam/Auth/SteamQRAuth.swift"
change(qr,"guard !response.challengeURL.isEmpty else {","guard AresAuthTransport.validateChallenge(response.challengeURL) else {")
change(qr,"if !pollResponse.newChallengeURL.isEmpty {","if !pollResponse.newChallengeURL.isEmpty {\n                guard AresAuthTransport.validateChallenge(pollResponse.newChallengeURL) else {\n                    throw SteamError.authenticationFailed(\"Untrusted Steam challenge.\")\n                }")
change(qr,"let pollResponse = try CAuthentication_PollAuthSessionStatus_Response.deserialize(from: responseData)","try Task.checkCancellation()\n            let pollResponse = try CAuthentication_PollAuthSessionStatus_Response.deserialize(from: responseData)")
change(base+"SwiftSteam/Auth/SteamTokenStore.swift",'"madeira.steam.tokens"','"io.v0idsys.ares.steam.tokens"')
signin=base+"SwiftSteam/SteamSignIn.swift"
change(signin,"                finishSignIn(account: tokens.accountName","                try Task.checkCancellation()\n                finishSignIn(account: tokens.accountName",2)
change(signin,"but Madeira could not save it","but ARES could not save it")
view=base+"SwiftSteam/SteamSignInView.swift"
change(view,"Madeira keeps a Steam sign-in","ARES keeps a Steam sign-in")
change(view,"Madeira signs in with Steam directly. Your password is sent only to Steam and is never stored. A sign-in token is kept in this device's Keychain until you sign out.","ARES sends authentication requests directly to Valve over HTTPS. QR approval is recommended. Passwords are not saved by ARES; a device-only Keychain token enables your Steam library.")
change(view,"UIDevice.current.userInterfaceIdiom == .pad ? .qr : .password",".qr")
change(base+"SwiftSteam/Helpers/SteamLog.swift",'SteamSignIn.flag("MADEIRA_STEAM_TRACE", default: false)','false')
change(base+"SwiftSteam/Helpers/SteamLog.swift","        LogStore.shared.log(message)","        // ARES drops authentication event logs.")
library=base+"Library.swift"
change(library,'static let title = "Madeira"','static let title = "ARES"')
change(library,"@State private var importCover = false","@State private var importCover = false\n    @State private var aresArtwork: AresArtworkDraft?")
p=ROOT/library
s=p.read_text()
start=s.index("                      let jpeg = UIImage(cgImage: thumbnail).jpegData",s.index(".fileImporter(isPresented: $importCover"))
end=s.index("        .confirmationDialog(",start)
s=s[:start]+'''                      true else { throw LibraryError.message(L("This image could not be opened.")) }
                aresArtwork = AresArtworkDraft(image: UIImage(cgImage: thumbnail))
            } catch { self.error = error.localizedDescription }
        }
        .sheet(item: $aresArtwork) { draft in
            AresArtworkEditor(draft: draft) { image in
                do {
                    guard let jpeg = image.jpegData(compressionQuality: 0.88) else { throw LibraryError.message("Could not encode artwork.") }
                    let dir = LibraryModel.documents.appendingPathComponent("madeira-art", isDirectory: true)
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let name = entry.id.uuidString + ".jpg"
                    try jpeg.write(to: dir.appendingPathComponent(name), options: .atomic)
                    LibraryCoverCache.Source.coverFileChanged(named: name)
                    entry.coverFile = name
                    model.save(entry)
                } catch { self.error = error.localizedDescription }
            }
        }
'''+s[end:]
s=s.replace("!leaving, !findCover, !importCover, !remove, !confirmReset","!leaving, !findCover, !importCover, aresArtwork == nil, !remove, !confirmReset")
p.write_text(s)
append(library,"AresArtwork.swift")

# ARES also hardens the authenticated Steam Connection Manager (CM) path.
cm=base+"SwiftSteam/Core/CMServerList.swift"
change(cm,"        var isHealthy: Bool { failCount < 3 }",'''        var isHealthy: Bool { failCount < 3 }
        var isValveEndpoint: Bool {
            let name = host.lowercased()
            guard port != 0, name.hasSuffix(".steamserver.net") || name.hasSuffix(".steampowered.com"),
                  name.utf8.allSatisfy({ (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 46 }),
                  !name.contains("..") else { return false }
            return true
        }''')
change(cm,"servers.filter { !excluding.contains($0.endpoint) }","servers.filter { $0.isValveEndpoint && !excluding.contains($0.endpoint) }")
change(cm,"servers.first(where: { !excluding.contains($0.endpoint) })","servers.first(where: { $0.isValveEndpoint && !excluding.contains($0.endpoint) })")
change(cm,"        let (data, response) = try await URLSession.shared.data(from: url)","""        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 30
        let session = URLSession(configuration: config, delegate: AresNoRedirect(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }
        let (data, response) = try await session.data(from: url)""")
change(cm,"              httpResponse.statusCode == 200 else {",'''              httpResponse.url?.scheme == "https",
              httpResponse.url?.host == "api.steampowered.com",
              httpResponse.url?.path == url.path,
              httpResponse.statusCode == 200, data.count <= 2_097_152 else {''')
change(cm,"            return CMServer(host: String(parts[0]), port: port)","""            let server = CMServer(host: String(parts[0]), port: port)
            return server.isValveEndpoint ? server : nil""")
change(cm,"\n        return cached\n","\n        return cached.filter { $0.isValveEndpoint }\n")
# The cached list is filtered again when used and before sending authentication data.
connection=base+"SwiftSteam/Core/SteamConnection.swift"
change(connection,"    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {",'''    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {''')
change(connection,"        currentEndpoint = server.endpoint",'''        guard server.isValveEndpoint else { throw SteamError.connectionFailed("Untrusted Steam CM endpoint") }
        currentEndpoint = server.endpoint''')
change(connection,"        let config = URLSessionConfiguration.default",'''        let config = URLSessionConfiguration.ephemeral
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCache = nil
        config.urlCredentialStorage = nil''')
# Disable signing-account read, write, handoff import and direct sign-in at the API boundary.
signing=base+"SigningRefresh.swift"
change(signing,"    static func load() -> SigningAccount? {\n        var query = item","    static func load() -> SigningAccount? {\n        guard SigningRefresh.enabled else { return nil }\n        var query = item")
change(signing,"    static func store(_ account: SigningAccount) -> Bool {\n        guard account.usable","    static func store(_ account: SigningAccount) -> Bool {\n        guard SigningRefresh.enabled else { return false }\n        guard account.usable")
change(signing,"    static func takeIn() {\n        let manager = FileManager.default","    static func takeIn() {\n        guard SigningRefresh.enabled else { return }\n        let manager = FileManager.default")
change(base+"AppleSignIn.swift","    func start(appleID: String, password: String) {\n        let appleID","    func start(appleID: String, password: String) {\n        guard SigningRefresh.enabled else { return }\n        let appleID")
change(base+"MadeiraApp.swift","        // ARES never imports installer Apple-account credentials.","        // ARES never imports installer Apple-account credentials.\n        SigningAccountStore.forget()\n        try? FileManager.default.removeItem(at: SigningAccountStore.handoff)")

# Original red angular ARES mark on a charcoal square. Lossless 1024px icon.
def contains(x,y,points):
    inside=False
    for i,(xi,yi) in enumerate(points):
        xj,yj=points[i-1]
        if (yi>y)!=(yj>y) and x < (xj-xi)*(y-yi)/(yj-yi)+xi: inside=not inside
    return inside
polys=[[(0.18,0.77),(0.45,0.19),(0.54,0.19),(0.82,0.77),(0.66,0.77),(0.50,0.40),(0.34,0.77)],
       [(0.37,0.65),(0.63,0.65),(0.68,0.77),(0.32,0.77)]]
n=1024
raw=bytearray()
for iy in range(n):
    raw.append(0)
    y=iy/n
    for ix in range(n):
        x=ix/n
        raw.extend((247,66,42) if any(contains(x,y,p) for p in polys) else (14,15,20))
def chunk(tag,data): return struct.pack(">I",len(data))+tag+data+struct.pack(">I",zlib.crc32(tag+data)&0xffffffff)
icon=b"\x89PNG\r\n\x1a\n"+chunk(b"IHDR",struct.pack(">IIBBBBB",n,n,8,2,0,0,0))+chunk(b"IDAT",zlib.compress(raw,9))+chunk(b"IEND",b"")
(ROOT/(base+"Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png")).write_bytes(icon)
print("ARES overlay applied to pinned source; signing credentials disabled, Valve transport installed, artwork editor enabled.")
