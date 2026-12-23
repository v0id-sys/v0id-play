"""Validate the package structure, project references and entitlement plist."""
from pathlib import Path
import plistlib
import re
import xml.etree.ElementTree as ET
root = Path(__file__).resolve().parents[1]
project = (root / 'v0idPlay.xcodeproj/project.pbxproj').read_text()
scheme = ET.parse(root / 'v0idPlay.xcodeproj/xcshareddata/xcschemes/v0idPlay.xcscheme')
ids = set(re.findall(r'^\s*([A-F0-9]{24}) = \{', project, re.M))
referenced = set(re.findall(r'\b[A-F0-9]{24}\b', project))
assert referenced == ids, f'Undefined project identifiers: {referenced - ids}'
for node in scheme.findall('.//BuildableReference'):
    assert node.attrib['BlueprintIdentifier'] in ids
for name in re.findall(r'path = "([^"]+)"; sourceTree = "<group>";', project):
    assert (root / 'Sources' / name).is_file(), name
with (root / 'Sources/Info.plist').open('rb') as f:
    info = plistlib.load(f)
assert info['CFBundleDisplayName'] == 'v0id Play'
with (root / 'Sources/v0idPlay.entitlements').open('rb') as f:
    ent = plistlib.load(f)
assert ent['com.apple.developer.kernel.increased-memory-limit'] is True
assert ent['com.apple.developer.kernel.extended-virtual-addressing'] is True
assert 'get-task-allow' not in ent, 'debug capability should be granted by development signing'
assert not any('madeira' in p.name.lower() for p in root.rglob('*'))
assert 'Experimental x64 interpreter with limited GDI graphics and XInput' in (root / 'Sources/v0idPlayApp.swift').read_text()
assert 'Sign-in not supported yet' in (root / 'Sources/SteamProvisioning.swift').read_text()
print('PASS: project references, scheme XML, property lists, source paths and runtime disclaimer')
