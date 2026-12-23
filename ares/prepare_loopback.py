#!/usr/bin/env python3
"""Integrate the independently written ARES local-only responder before native compilation."""
from pathlib import Path
import sys, subprocess
root=Path(sys.argv[1]).resolve()
here=Path(__file__).resolve().parent
rust=root/'build/rppairing-ios'
manifest=rust/'Cargo.toml'
s=manifest.read_text()
assert s.count('[dependencies]') == 1
manifest.write_text(s.replace('[dependencies]','[dependencies]\nboringtun = { version = "=0.7.0", default-features = false }'))
(rust/'src/ares_loopback.rs').write_bytes((here/'AresLoopback.rs').read_bytes())
p=rust/'src/lib.rs'
s=p.read_text()
assert s.count('mod apple_id;')==1
p.write_text(s.replace('mod apple_id;', 'mod apple_id;\nmod ares_loopback;'))
p=root/'app/Madeira/MadeiraRPPairing.h'
s=p.read_text()
assert s.rstrip().endswith('#endif')
p.write_text(s.rstrip()[:-6]+'int32_t ares_wireguard_start(const uint8_t *private_key, const uint8_t *peer_public_key);\n\n#endif\n')
# Preserve the resolved upstream versions when adding the exact new dependency.
if '--fixture' not in sys.argv:
    subprocess.run(['cargo','update','--manifest-path',str(manifest),'--workspace'],check=True)
