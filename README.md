# v0id Play

An independent iOS PC-game compatibility research project. All project code was
written specifically for v0id Play; no Madeira code or binaries are included.

## Developer preview 0.3.0

This is **not yet a playable Steam or Windows gaming emulator**. The goal is to
execute legitimately owned PC games on an iPhone locally with native device
input and graphics translation, not remote-stream them.

### Download

Open V0ID.ONLINE on iPhone (run `v0` in a-Shell), then tap **Install v0id Play**.
It automatically retrieves and verifies the latest published unsigned developer
IPA and opens signing review. Public builds are also listed at
[Releases](https://github.com/v0id-sys/v0id-play/releases). A development-signing
workflow is needed for installation. This build does not contain the genuine
Steam client itself or a working commercial game launcher.

### Working milestones

- Native SwiftUI library and import of user-owned game folders/Windows executables.
- PE architecture inspection.
- Original bounded x64 PE32+ loader and interpreter with validated executable
  sections, tiny register arithmetic, comparisons, branches, calls/returns and
  a whitelist of KERNEL32, USER32, GDI32 and XInput calls. No host-code execution
  by imported Windows binaries. The original CPU example returns 42.
- **Interactive guest playground:** a reproducibly generated Windows x64 PE
  executes a persistent game loop, reads XInputGetState, updates its own guest
  registers and draws squares through GDI PatBlt into an iOS-displayed framebuffer.
  Move the large square with the D-pad or a controller to touch the target.
  This is an original low-level diagnostic, not a commercial game or DirectX.
- Real Win64-style stack and bounded virtual memory, RIP-relative and stack
  operands, cooperative Sleep and a persistent instruction stream. The live
  session bounds render operations and cancels a non-yielding guest.
- Real 128 MiB image ceiling with a user-specified upper memory cap, dynamic iOS
  headroom reserve, and bounded instruction count.
- Independent ARM64 code emitter for a short register-only x64 block and an
  explicit debugger-attached device probe. It is not a full JIT compiler;
  executable-memory capability on iOS has not been proven in this release.
- Native touch input test and automatic iOS GameController connection detection,
  including supported Bluetooth pads. The limited XInputGetState bridge now
  receives those native snapshots inside the guest.
- Actual device memory and app-footprint reporting, requested Memory+ and
  extended address-space entitlements. Swap and JIT-cache settings are plans,
  not additional physical RAM or implemented allocation.
- Direct, user-initiated HTTPS download of Valve's official Windows installer
  from the URL linked on Steam's official installation page. Redirects are
  restricted to explicit Valve distribution hostnames and the installer path.
  Download is capped at 32 MiB. Basic PE-header check and local SHA-256 display
  are not Authenticode publisher verification. Installer isn't executed.
- No custom Steam password prompt, authentication token storage, telemetry or
  v0id-operated authentication server.

### Remaining work

Steam client execution and account access are **not available**. The actual
compatibility runtime needs x86/WoW64, nearly complete x64 execution, Windows
memory/loader and process APIs, DLL loading, networking, filesystem, Win32
UI, audio, real Direct3D-to-Metal translation and full guest HID integration.
See [independent runtime architecture and milestones](docs/RUNTIME-ARCHITECTURE.md).
A legitimate Steam client must run and handle authentication itself; ordinary
Steam OpenID cannot grant the app game-download capabilities. No DRM bypass.

### Development

Run portable C tests (Linux or macOS):

```sh
python3 Tests/build_demo.py --check
bash Tests/run_core_tests.sh
python3 Tests/check_structure.py
```

Build a developer IPA on macOS with Xcode:

```sh
bash build-ipa.sh
# Or use your own development team:
DEVELOPMENT_TEAM=YOUR_TEAM_ID bash build-ipa.sh
```

The unsigned IPA is at `build/v0idPlay-0.3.0.ipa`. The workflow builds and publishes
a commit-specific prerelease after tests pass. Development signing must
actually grant the requested memory capabilities, and a real device test is
required. The source project does not automatically attach a JIT debugger.

### Verification

Host tests cover guest loading, arithmetic, branches, calls, ExitProcess,
malformed input, capped memory/instruction execution, the ARM64 emitter's
words, actual guest-rendered framebuffer pixels, XInput input and persistent frames. Device tests for Bluetooth, multi-touch, memory limits, JIT execution,
installer download and runtime behavior remain required. No full Steam sign-in
or commercial game compatibility is established.

References: Microsoft PE format documentation, Apple GameController and memory
entitlement documentation, and Valve's official Steam install page.
