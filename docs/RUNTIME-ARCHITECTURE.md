# Independent local PC compatibility architecture

This is an original implementation, not a rebranded existing runner. Only
public architectural descriptions of other iOS runners informed the target
design. We have not imported their launcher, runtime ports, patches, binaries,
assets or account-handling code.

## Target and current reality

| Layer | Target | v0id Play 0.3 source |
| --- | --- | --- |
| CPU | high-coverage x86/x64 dynamic translation, e.g. upstream FEX | bounded original x64 interpreter; limited ARM64 emission probe only |
| Windows | upstream Wine ARM64EC/WoW64 adapted to a single iOS process | PE32+ mapping, virtual stack, selected Win64 calls; no Wine |
| Graphics | original iOS host display plus upstream Direct3D translation | 320x180 GDI-style RGBA surface; no Direct3D or Metal shader conversion |
| Input | keyboard, mouse, XInput/HID and remappable touch | native controller + touch to guest XInputGetState player one |
| Steam | Valve's own Windows client inside the compatibility environment | Valve installer staging; no login or game delivery |
| Memory | real device headroom, allocation ceilings, safe code cache | budgeted guest image/stack/frame, no extra RAM or virtual swap |

The architecture of established local runners shows why the complete engine
is the critical path rather than additional launcher screens. This preview
does not support commercial games. The built-in guest playground is an
original x64 PE emitted from documented machine encodings. A Windows ABI
shim supplies only the explicitly implemented display, timing and input calls.

## Upstream candidates, not included

- FEX: https://github.com/FEX-Emu/FEX — the official upstream targets ARM64
  Linux; iOS requires its own host adaptation and a real JIT/ABI test.
- Wine: https://www.winehq.org/ and https://gitlab.winehq.org/wine/wine —
  standard Windows compatibility APIs. Upstream does not provide a finished
  jailed-iOS Steam environment. ARM64EC and WoW64 need verification.
- DXMT: https://github.com/3Shain/dxmt — upstream macOS Metal implementation
  for D3D10/11. Its Wine driver integration and iOS platform availability
  must be independently ported and tested.
- Microsoft PE/COFF format: https://learn.microsoft.com/windows/win32/debug/pe-format
- Valve installer distribution: https://store.steampowered.com/about/

Before incorporating any upstream project freeze a reviewed commit, record its
license and source provenance, include notices and required corresponding
source, and build from original upstream rather than a downstream iOS fork.
No downloading opaque runtime DLLs, repackaging someone else's IPA or
substituting a fake Steam sign-in screen.

## Gates to claim Steam gameplay

1. Real device: sign, install, run original PE CPU/graphics/input diagnosis,
   test controller and multi-touch, confirm debugger-attached emitter probe.
2. CPU/ABI: independently adapt full x64/x86 execution, signal/exception
   delivery, thread/TLS and high address space. Test real upstream CPU suite,
   not just our own opcode examples.
3. Windows: loader and DLLs, filesystem, registry, thread/process semantics,
   in-process Windows server, sockets and audio. Run unmodified upstream
   Wine conformance tests and free Windows demos.
4. Graphics: device and surface lifecycle, D3D11 and shader translation,
   texture and presentation correctness. Validate with open graphics tests.
5. Steam: run Valve's genuine installer and client, let Valve handle account
   login/Steam Guard/ownership, then install a legitimately owned game. No
   credential collection or license bypass. Validate first with an explicitly
   supported lightweight title, and no unsupported kernel anti-cheat claims.
6. Compatibility: tested titles/device/OS/signing combinations, frame times,
   memory, input and resume. Touch mappings provide virtual controls rather
   than guaranteed original touchscreen behavior for all Windows games.

All code downloaded from upstream must be auditable and build-pinned. No
analytics, remote game streaming or custom Steam authentication service is
required for the local diagnostic.
