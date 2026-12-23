# v0id Play

An independent iOS PC-game compatibility research project. All project code was
written specifically for v0id Play; no Madeira code or binaries are included.

## Developer preview 0.2.0

This is **not yet a playable Steam or Windows gaming emulator**. The goal is to
execute legitimately owned PC games on an iPhone locally with native device
input and graphics translation, not remote-stream them.

### Download

Open [Releases](https://github.com/v0id-sys/v0id-play/releases) and download the
unsigned `v0idPlay-0.2.0.ipa` developer preview from the build for the desired
commit. Verify its SHA-256 against the companion asset. A development-signing
workflow is needed for installation. This build does not contain the genuine
Steam client itself or a working commercial game launcher.

### Working milestones

- Native SwiftUI library and import of user-owned game folders/Windows executables.
- PE architecture inspection.
- Original bounded x64 PE32+ loader and interpreter with validated executable
  sections, tiny register arithmetic, comparisons, branches, calls/returns and
  a narrow, abstract KERNEL32 ExitProcess import. No host-code execution by
  imported Windows binaries. The built-in original example returns 42.
- Real 128 MiB image ceiling with a user-specified upper memory cap, dynamic iOS
  headroom reserve, and bounded instruction count.
- Independent ARM64 code emitter for a short register-only x64 block and an
  explicit debugger-attached device probe. It is not a full JIT compiler;
  executable-memory capability on iOS has not been proven in this release.
- Native touch input test and automatic iOS GameController connection detection,
  including supported Bluetooth pads. No guest input injection yet.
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
UI, audio, graphics translation to Metal and guest HID/XInput integration.
A legitimate Steam client must run and handle authentication itself; ordinary
Steam OpenID cannot grant the app game-download capabilities. No DRM bypass.

### Development

Run portable C tests (Linux or macOS):

```sh
bash Tests/run_core_tests.sh
python3 Tests/check_structure.py
```

Build a developer IPA on macOS with Xcode:

```sh
bash build-ipa.sh
# Or use your own development team:
DEVELOPMENT_TEAM=YOUR_TEAM_ID bash build-ipa.sh
```

The unsigned IPA is at `build/v0idPlay-0.2.0.ipa`. The workflow builds and publishes
a commit-specific prerelease after tests pass. Development signing must
actually grant the requested memory capabilities, and a real device test is
required. The source project does not automatically attach a JIT debugger.

### Verification

Host tests cover guest loading, arithmetic, branches, calls, ExitProcess,
malformed input, capped memory/instruction execution and the ARM64 emitter's
words. Device tests for Bluetooth, multi-touch, memory limits, JIT execution,
installer download and runtime behavior remain required. No full Steam sign-in
or commercial game compatibility is established.

References: Microsoft PE format documentation, Apple GameController and memory
entitlement documentation, and Valve's official Steam install page.
