# v0id Play — original iOS developer foundation 0.1.0

**Status: developer source foundation, not a playable Windows/Steam emulator.**
The app code in this archive was written independently. No Madeira source,
binaries, input code, authentication code, proprietary game assets, or account
credentials are included. The repository is intended to be separate from
v0id-sys's Windows showcase and browser repositories.

## This version

- A native, SwiftUI iOS app with an original interface.
- Local folder / EXE import, transactional metadata persistence and bounded
  Windows PE header inspection identifying x86/x64/ARM64 executables.
- A live touch controller test: two analog sticks, D-pad, buttons, shoulders,
  triggers, and a display of normalized combined input.
- Apple's GameController framework detects attached Bluetooth or other
  OS-supported controllers; disconnect clears physical input.
- Physical memory, app footprint, and iOS per-process available-memory estimate.
- Stored requested game RAM, JIT cache and disk-swap preferences, clearly marked
  as planning only until an execution backend is linked.
- Increased Memory Limit and Extended Virtual Addressing entitlements requested
  in the project; whether they are granted depends on signing and device.
- A debugger-attached diagnostic (not a proof of executable JIT capability).
- No Steam sign-in form, credentials, token storage, telemetry, or remote relay.
  The only external link opens official Steam support in the system browser.

## Build

Open v0idPlay.xcodeproj on a Mac with Xcode, select a development team,
connect the iPhone, enable Developer Mode where necessary and build Debug.
The app requests the two memory capabilities but your developer provisioning
profile must grant them. Do not silently strip them and report Memory+ as
active. Development signing is needed for a debugger to attach.

Unsigned IPA, for a development-signing workflow:

    bash build-ipa.sh

The output is build/v0idPlay-0.1.0.ipa. To build using your own configured
development team:

    DEVELOPMENT_TEAM=YOUR_TEAM_ID bash build-ipa.sh

A GitHub Actions workflow is provided to generate an unsigned artifact after
the source is uploaded to a repository. It is not enabled or run from this
archive. This build machine had no macOS SDK, so compilation, signing, device
behaviour and the requested capabilities are **unverified**.

## Input verification on device

1. Pair an Xbox / PlayStation / MFi controller in iOS Settings.
2. Open Controls; verify the device name, sticks, buttons and triggers update.
3. Disconnect it; physical state must clear and touch controls continue working.
4. Test simultaneous touch inputs and switch the app to the background; touch
   state must release. Touch is a virtual controller, not automatic native
   touchscreen support inside every Windows game. Some PC games eventually
   need virtual keyboard/mouse mapping.

## Engine roadmap (not implemented)

1. Create an independent licensed iOS ARM64 compatibility runtime. Evaluate
   upstream FEX-Emu, Wine and Metal/D3D translation projects as external
   dependencies with their own licenses; do not copy Madeira-specific ports.
   iOS process, platform ABI, executable-memory, and Windows loader work
   will be substantial. Run a minimal guest executable before claiming support.
2. Attach the InputHub snapshots to the guest HID/XInput and mapped
   keyboard/mouse backend, with per-game editable control layouts.
3. Apply memory preferences in the guest allocator, enforce headroom,
   handle memory pressure and optionally implement bounded disk-backed
   storage. Swap is not physical RAM. Add measured JIT cache management.
4. Implement developer-authorized JIT setup using Apple's supported
   debugger pathway; validate on the actual iOS version and signing profile.
   This app does not enable or execute translated JIT code yet.
5. Start with user-imported games the user owns. For Steam, use official
   Steam authentication wherever possible and independent, auditable code.
   Steam OpenID is identity only, not entitlement to download/install depots.
   No authentication secrets should leave the device except in communications
   with the authorized provider; never store credentials in ordinary files.
   Do not bypass Steam DRM, game license restrictions or anti-cheat.

Official references:
- https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.increased-memory-limit
- https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.kernel.extended-virtual-addressing
- https://developer.apple.com/documentation/gamecontroller
- https://partner.steamgames.com/doc/features/auth

## Current validation

The source and project structure were checked on Linux. Native compilation
and device tests have not been run. The app does not contain a runnable
Windows execution core, Steam downloader, native guest input injection,
actual JIT compiler, or physical memory allocator.
