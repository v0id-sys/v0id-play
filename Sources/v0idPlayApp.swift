import SwiftUI
import Combine
import UniformTypeIdentifiers

@main struct V0idPlayApp: App {
    @StateObject private var games = GameStore()
    @StateObject private var input = InputHub()
    var body: some Scene {
        WindowGroup {
            TabView {
                LibraryScreen(store: games, hub: input).tabItem { Label("Library", systemImage: "square.grid.2x2") }
                SteamScreen().tabItem { Label("Steam", systemImage: "arrow.down.circle") }
                InputScreen(hub: input).tabItem { Label("Controls", systemImage: "gamecontroller") }
                RuntimeScreen().tabItem { Label("Runtime", systemImage: "cpu") }
            }
            .tint(Color(red: 0.39, green: 0.91, blue: 0.75))
            .preferredColorScheme(.dark)
        }
    }
}

struct LibraryScreen: View {
    @ObservedObject var store: GameStore
    @ObservedObject var hub: InputHub
    @State private var showImport = false
    @State private var pendingDelete: LocalGame?
    @AppStorage("gameMemoryMiB") private var requestedMemory = 2048.0
    @State private var report: GuestRunReport?
    @State private var isRunning = false
    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("v0id").font(.system(size: 42, weight: .heavy, design: .monospaced))
                        Text("PLAY / LOCAL PC GAMES").font(.caption.monospaced()).foregroundStyle(.mint)
                        Text("Run the original interactive x64 diagnostic or import a Windows executable to test the experimental local runtime. Steam and commercial games are not supported yet.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button { showImport = true } label: {
                            Label(store.importing ? "Importing…" : "Import game", systemImage: "plus.circle.fill")
                                .frame(maxWidth: .infinity)
                        }.buttonStyle(.borderedProminent).disabled(store.importing)
                        if store.importing { ProgressView() }
                        NavigationLink {
                            GuestDisplayScreen(hub: hub, gameURL: nil, name: "Guest playground")
                        } label: { Label("Play x64 guest demo", systemImage: "gamecontroller.fill") }
                    }.padding(.vertical, 8)
                }
                Section("On this device") {
                    if store.games.isEmpty { Text("No imported games").foregroundStyle(.secondary) }
                    ForEach(store.games) { g in
                        NavigationLink {
                            List {
                                Section("Detected executables") {
                                    ForEach(g.executablePaths.indices, id: \.self) { i in
                                        VStack(alignment: .leading) {
                                            Text(g.executablePaths[i]).font(.subheadline)
                                            Text(g.architectures[i]).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                                Section("Execution") {
                                    Text("Experimental x64 interpreter with limited GDI graphics and XInput. Unsupported executables stop with a diagnostic; this does not run complete Windows games.")
                                        .foregroundStyle(.secondary)
                                    ForEach(g.executablePaths.indices, id: \.self) { i in
                                        if g.architectures[i] == "Windows x64" {
                                            Button {
                                                isRunning = true; report = nil
                                                Task {
                                                    defer { isRunning = false }
                                                    do { report = try await GuestRuntime.run(store.executableURL(g, index: i), requestedMiB: requestedMemory) }
                                                    catch { store.error = error.localizedDescription }
                                                }
                                            } label: { Label("Test " + g.executablePaths[i], systemImage: "play.circle") }
                                            .disabled(isRunning)
                                            if let url = try? store.executableURL(g, index: i) {
                                                NavigationLink {
                                                    GuestDisplayScreen(hub: hub, gameURL: url, name: g.name)
                                                } label: { Label("Run with guest display", systemImage: "display") }
                                            }
                                        }
                                    }
                                    if isRunning { ProgressView("Running bounded guest test…") }
                                    if let report { GuestReportView(report: report) }
                                }
                                Section {
                                    Button("Remove copied game", role: .destructive) { pendingDelete = g }
                                }
                            }.navigationTitle(g.name)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(g.name).font(.headline)
                                Text("\(g.executablePaths.count) executable(s)").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                Section("Account security") {
                    Label("No Steam sign-in in this build", systemImage: "lock.shield")
                    Text("Steam passwords, cookies and authentication tokens are not requested or stored.")
                        .font(.caption).foregroundStyle(.secondary)
                    Link("Open official Steam account security", destination: URL(string: "https://help.steampowered.com/en/faqs/view/6639-EB3C-EC79-FF60")!)
                }
            }.navigationTitle("Library")
            .fileImporter(isPresented: $showImport, allowedContentTypes: [.folder, UTType(filenameExtension: "exe") ?? .data], allowsMultipleSelection: false) { result in
                switch result {
                case .success(let urls): if let url = urls.first { Task { await store.add(url) } }
                case .failure(let error): store.error = error.localizedDescription
                }
            }
            .alert("Import / library error", isPresented: Binding(get: { store.error != nil }, set: { if !$0 { store.error = nil } })) {
                Button("OK") { store.error = nil }
            } message: { Text(store.error ?? "") }
            .confirmationDialog("Remove local copy?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
                Button("Remove", role: .destructive) { if let g = pendingDelete { store.remove(g) }; pendingDelete = nil }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: { Text("The original file outside v0id Play is not removed.") }
        }
    }
}

struct GuestDisplayScreen: View {
    @ObservedObject var hub: InputHub
    let gameURL: URL?
    let name: String
    @AppStorage("gameMemoryMiB") private var memory = 2048.0
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var session = LiveGuestSession()
    private let frames = Timer.publish(every: 1.0 / 60.0, on: .main, in: .common).autoconnect()
    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12).fill(Color.black)
                    if let frame = session.image {
                        Image(decorative: frame, scale: 1)
                            .resizable().interpolation(.none).scaledToFit()
                    } else {
                        Text(session.status).font(.caption.monospaced()).foregroundStyle(.secondary).padding()
                    }
                }.aspectRatio(16.0/9.0, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 12))
                Text(session.status).font(.caption.monospaced()).foregroundStyle(.secondary)
                HStack {
                    Label(hub.controllers.first ?? "Touch controls", systemImage: "gamecontroller")
                        .font(.subheadline)
                    Spacer()
                    Button(session.running ? "Stop" : "Start") {
                        if session.running { session.stop(); hub.releaseTouch() }
                        else { session.start(url: gameURL, requestedMiB: memory) }
                    }.buttonStyle(.borderedProminent)
                }
                if gameURL == nil {
                    Text("Move the large square to the small target. The game loop is x64 code inside an original Windows PE file, not a native Swift game.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                HStack(alignment: .center) {
                    VStack(spacing: 5) {
                        guestButton("UP", "↑")
                        HStack(spacing: 5) { guestButton("LEFT", "←"); guestButton("RIGHT", "→") }
                        guestButton("DOWN", "↓")
                    }
                    Spacer()
                    VStack(spacing: 5) {
                        guestButton("Y","Y")
                        HStack(spacing: 5) { guestButton("X","X"); guestButton("B","B") }
                        guestButton("A","A")
                    }
                }
                HStack { guestButton("LB","LB"); guestButton("LT","LT"); Spacer(); guestButton("RT","RT"); guestButton("RB","RB") }
                HStack { guestButton("VIEW","VIEW"); Spacer(); guestButton("MENU","MENU") }
                Text("Experimental GDI framebuffer · XInput player 1 · No Direct3D, Wine or Steam client in this build.")
                    .font(.caption2).foregroundStyle(.secondary)
            }.padding()
        }
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .onAppear { session.start(url: gameURL, requestedMiB: memory) }
        .onDisappear { session.stop(); hub.releaseTouch() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { session.stop(); hub.releaseTouch() }
        }
        .onReceive(frames) { _ in
            if scenePhase == .active { session.tick(hub.combined, assistDPad: gameURL == nil) }
        }
    }
    private func guestButton(_ id: String, _ title: String) -> some View {
        Text(title).font(.system(size: 14, weight: .bold, design: .monospaced))
            .frame(width: 50, height: 46)
            .background(hub.combined.buttons.contains(id) ? Color.mint.opacity(0.8) : Color.gray.opacity(0.25),
                        in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in hub.setButton(id, pressed: true) }
                .onEnded { _ in hub.setButton(id, pressed: false) })
            .accessibilityLabel(id)
    }
}

struct InputScreen: View {
    @ObservedObject var hub: InputHub
    @Environment(\.scenePhase) private var phase
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack {
                        Image(systemName: "gamecontroller.fill").font(.title2)
                        VStack(alignment: .leading) {
                            Text(hub.controllers.first ?? "No controller connected").font(.headline)
                            Text(hub.controllers.isEmpty ? "Pair a Bluetooth controller in iOS Settings." : "Controller detected by iOS")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding().background(.thinMaterial, in: RoundedRectangle(cornerRadius: 18))
                    Text("Touch + controller input test").font(.title3.bold())
                    Text("Press or drag the native touch controls. Connect a controller to test both input paths together.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    VStack(spacing: 16) {
                        HStack(spacing: 12) {
                            touchButton("LT"); touchButton("LB"); Spacer(); touchButton("RB"); touchButton("RT")
                        }
                        HStack {
                            stick("MOVE", right: false)
                            Spacer()
                            stick("LOOK", right: true)
                        }
                        HStack(alignment: .center) {
                            VStack(spacing: 5) {
                                touchButton("UP")
                                HStack(spacing: 5) { touchButton("LEFT"); touchButton("RIGHT") }
                                touchButton("DOWN")
                            }
                            Spacer()
                            VStack(spacing: 5) {
                                touchButton("Y")
                                HStack(spacing: 5) { touchButton("X"); touchButton("B") }
                                touchButton("A")
                            }
                        }
                        HStack { touchButton("VIEW"); Spacer(); touchButton("MENU") }
                    }.padding().background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 24))
                    let state = hub.combined
                    GroupBox("Live merged input") {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Left \(state.lx, specifier: "%.2f"), \(state.ly, specifier: "%.2f")")
                            Text("Right \(state.rx, specifier: "%.2f"), \(state.ry, specifier: "%.2f")")
                            Text("Triggers \(state.lt, specifier: "%.2f") / \(state.rt, specifier: "%.2f")")
                            Text(state.buttons.isEmpty ? "Buttons: —" : "Buttons: " + state.buttons.sorted().joined(separator: ", "))
                        }.font(.system(.subheadline, design: .monospaced)).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Text("The test is live. Windows XInput/HID injection requires a full guest input backend and is not implemented.")
                        .font(.caption).foregroundStyle(.secondary)
                }.padding()
            }.navigationTitle("Controls")
            .onDisappear { hub.releaseTouch() }
            .onChange(of: phase) { _, new in if new != .active { hub.releaseTouch() } }
        }
    }
    private func touchButton(_ id: String) -> some View {
        let active = hub.combined.buttons.contains(id) || (id == "LT" && hub.combined.lt > 0) || (id == "RT" && hub.combined.rt > 0)
        return Text(id).font(.system(size: 11, weight: .bold, design: .rounded))
            .frame(width: 44, height: 44)
            .background(active ? Color.mint : Color.gray.opacity(0.22), in: RoundedRectangle(cornerRadius: 12))
            .foregroundStyle(active ? Color.black : Color.primary)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in hub.setButton(id, pressed: true) }
                .onEnded { _ in hub.setButton(id, pressed: false) })
            .accessibilityLabel(id)
    }
    private func stick(_ label: String, right: Bool) -> some View {
        let x = right ? hub.combined.rx : hub.combined.lx
        let y = right ? hub.combined.ry : hub.combined.ly
        return VStack(spacing: 6) {
            GeometryReader { geo in
                let diameter = min(geo.size.width, geo.size.height)
                let r = diameter * 0.33
                ZStack {
                    Circle().fill(Color.gray.opacity(0.2))
                    Circle().stroke(.mint.opacity(0.5), lineWidth: 1)
                    Circle().fill(.mint).frame(width: diameter * 0.28, height: diameter * 0.28)
                        .offset(x: CGFloat(x) * r, y: -CGFloat(y) * r)
                }.contentShape(Circle())
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        let dx = value.location.x - geo.size.width / 2
                        let dy = value.location.y - geo.size.height / 2
                        let scale = max(r, hypot(dx, dy))
                        hub.setStick(right: right, x: Float(dx / scale), y: Float(-dy / scale))
                    }.onEnded { _ in hub.setStick(right: right, x: 0, y: 0) })
            }.frame(width: 110, height: 110)
            Text(label).font(.caption2.monospaced()).foregroundStyle(.secondary)
        }
    }
}

struct RuntimeScreen: View {
    @AppStorage("gameMemoryMiB") private var gameMemory = 2048.0
    @AppStorage("jitCacheMiB") private var jitCache = 512.0
    @AppStorage("swapMiB") private var swap = 0.0
    private let mib: UInt64 = 1_048_576
    @State private var report: GuestRunReport?
    @State private var jitResult: String?
    @State private var confirmJIT = false
    var body: some View {
        NavigationStack {
            Form {
                Section("Actual device memory") {
                    TimelineView(.periodic(from: .now, by: 2)) { _ in
                        let headroom = Int(vp_available_bytes() / mib)
                        let footprint = vp_footprint_bytes()
                        VStack(alignment: .leading, spacing: 12) {
                            LabeledContent("Physical RAM", value: "\(ProcessInfo.processInfo.physicalMemory / mib) MiB")
                            LabeledContent("App footprint", value: footprint == UInt64.max ? "Unavailable" : "\(footprint / mib) MiB")
                            LabeledContent("iOS reported headroom", value: "\(headroom) MiB")
                            let plan = BudgetPlan(headroomMiB: headroom, requestedGameMiB: Int(gameMemory),
                                                  jitCacheMiB: Int(jitCache), reserveMiB: 384)
                            LabeledContent("Conservative game estimate", value: "\(plan.suggestedGameMiB) MiB")
                            Text(plan.fits ? "Requested budget currently fits the estimate." : "Requested budget exceeds current estimated headroom.")
                                .font(.caption).foregroundStyle(plan.fits ? Color.mint : Color.orange)
                        }
                    }
                }
                Section("Guest budget preferences") {
                    VStack(alignment: .leading) {
                        LabeledContent("Requested game RAM", value: "\(Int(gameMemory)) MiB")
                        Slider(value: $gameMemory, in: 512...5120, step: 256).accessibilityLabel("Requested game RAM")
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("Requested JIT cache", value: "\(Int(jitCache)) MiB")
                        Slider(value: $jitCache, in: 128...1024, step: 128).accessibilityLabel("Requested JIT cache")
                    }
                    VStack(alignment: .leading) {
                        LabeledContent("Requested disk swap", value: "\(Int(swap)) MiB")
                        Slider(value: $swap, in: 0...4096, step: 512).accessibilityLabel("Requested disk swap")
                    }
                    Text("The interpreter uses the requested game RAM as an upper cap, with a hard 128 MiB image limit and available-memory reserve. JIT cache and swap remain saved preferences; no extra physical RAM or swap file is allocated.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("JIT and signing") {
                    TimelineView(.periodic(from: .now, by: 2)) { _ in
                        LabeledContent("Debugger", value: vp_debugger_attached() ? "Attached" : "Not attached")
                    }
                    LabeledContent("Translation engine", value: "Restricted x64 / ARM64")
                    LabeledContent("Memory+ capability", value: "Requested at signing")
                    Button("Run x64 PE self-test") { report = GuestRuntime.selfTest() }
                    if let report { GuestReportView(report: report) }
                    Button("Run debugger-attached JIT probe") { confirmJIT = true }
                        .disabled(!vp_debugger_attached())
                    if let jitResult { Text(jitResult).font(.caption) }
                    Text("The JIT probe translates one small register-only block. It does not compile whole games. Developer signing and an attached debugger are required; iOS can refuse executable memory or terminate the app.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section {
                    Text("No telemetry or account handling is implemented. No Madeira code is included.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.navigationTitle("Runtime")
            .confirmationDialog("Run experimental JIT probe?", isPresented: $confirmJIT, titleVisibility: .visible) {
                Button("Test JIT") {
                    let result = vp_jit_probe()
                    jitResult = result.status == 0
                        ? "ARM64 code executed: result \(result.value) (\(result.instruction_words) words)"
                        : "JIT not verified (status \(result.status)); this is not a successful JIT test."
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Development test only. iOS may reject executable memory or close the app.") }
        }
    }
}

struct GuestReportView: View {
    let report: GuestRunReport
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(report.message).font(.headline)
                .foregroundStyle(report.status == 0 ? Color.mint : Color.orange)
            if report.status == 0 { Text("Exit code: \(report.exitCode)") }
            else { Text("Guest RVA: " + String(format: "0x%08x", report.faultRVA)) }
            Text("Instructions: \(report.instructions)")
            Text(String(format: "Mapped image: %.2f MiB", report.mappedMiB))
        }.font(.caption.monospaced()).accessibilityElement(children: .combine)
    }
}
