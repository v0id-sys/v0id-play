# ARES — on-device PC game compatibility for iOS

ARES supersedes the earlier v0id Play experimental runtime. The new build
uses a pinned Madeira source checkout, including the Wine/FEX/graphics/Dock
runtime, rather than the earlier demonstration executable. This is a
source-built derivative, not a renamed downloaded IPA. The application has
an ARES logo, dark red-accent interface, and a new cover-art editor.

## Build and install

The GitHub Actions workflow builds real device ARM64 IPAs on macOS/Xcode,
including the runtime components, then checks application identity, contents
and ZIP integrity. The public release is created only on successful builds.
Use V0ID.ONLINE's Install ARES button once a verified ARES release is published.

- `Ares-1.1.0.ipa`: includes the built-in debugger helper; omits the
  independent memory diagnostic extension. The signed app requests Memory+.
- `Ares-Full-1.1.0.ipa`: includes both extensions.
- For phone-only JIT, install WireGuard from the App Store, export/import
  ARES-Loopback from ARES, enable that tunnel, and use the in-app iOS 27 pairing.
  Only 10.7.0.1/32 is routed through localhost; no internet or Steam traffic.
  Device-local keys are generated in the Keychain. The responder uses
  BoringTun 0.7.0 (BSD-3-Clause) and independently written packet reflection.
  JIT is attempted before game launch; it is not a permanent entitlement.
  The helper must be validly signed and Memory+ must be granted by Apple.
- The bundle identity stays `io.v0idsys.play` for signing continuity.
  Internal Madeira runtime identifiers are retained for compatibility.

## Authentication and security

ARES retains Steam password/Steam Guard and QR login. The independently
written ARES transport allowlists five Valve authentication operations,
uses a fresh ephemeral HTTPS session, disables cookies, cache and redirects,
validates the final endpoint and bounds the payload. Steam QR challenges
are restricted to HTTPS s.team/q/. QR approval is the preferred option.
The upstream protocol implementation and RSA/Steam Guard flow remain in
use; Steam library sessions still require Valve-issued tokens. The Keychain
service is distinct from Madeira and uses device-only, unlocked access.
Auth diagnostics are disabled. Installer Apple-account import and
in-runner signing refresh are disabled; sign exclusively in V0ID.ONLINE.
No ARES server receives passwords or tokens. Windows guest processes and
the JIT runtime still present residual security risk; this is not an
independent security audit or a guarantee of safety.

## Artwork

Open a game's details, choose a cover image, select Fit entire banner or
Fill cover, drag and zoom to position it, then Save. The image is downsampled
and the final portrait cover is rendered locally. Wide artwork is preserved
in Fit mode with letterboxing. The iOS home-screen icon is a separate
square asset.

## Source and licenses

Based on [Madeira](https://github.com/willfaust/Madeira/tree/fbad430410b4075192166172447c859714726de9)
at exact commit `fbad430410b4075192166172447c859714726de9` and its pinned
submodules. ARES overlay source is in `ares/`. Upstream copyrights,
GPL-3.0-or-later license, Madeira Converter Exception, and component notices
are retained. Build outputs include corresponding source and relinking
inputs, provenance and checksums; see upstream `docs/LICENSING.md`. Join
split archives in filename order, e.g. `cat ares-source.tar.gz.part-* | tar -xzf -`.
Earlier prototype source is retained for historical reference only and is
not used for the ARES IPA.

Hardware validation is still required: actual Steam sign-in, game
installation, JIT attachment, memory pressure and controller/touch tests
on iPhone. No promise that every Windows title is compatible.
