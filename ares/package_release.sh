#!/usr/bin/env bash
set -euo pipefail
mkdir -p release
# Keep a full helper-enabled build and a single-App-ID version for free signing.
cp dist/Madeira.ipa release/Ares-Full-1.0.0.ipa
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
unzip -q dist/Madeira.ipa -d "$work"
app="$work/Payload/Madeira.app"
test -f "$app/Madeira"
rm -rf "$app/PlugIns" "$app/Extensions" "$app/Watch" "$app/AppClips"
codesign --force --sign - --entitlements app/Madeira/Madeira.entitlements "$app"
(cd "$work" && /usr/bin/zip -qry "$OLDPWD/release/Ares-1.0.0.ipa" Payload)
python3 tools/build/runtime-components.py ipa release/Ares-1.0.0.ipa
python3 - <<'PY'
import zipfile, plistlib
for filename, single in [('release/Ares-1.0.0.ipa',True),('release/Ares-Full-1.0.0.ipa',False)]:
    with zipfile.ZipFile(filename) as z:
        assert z.testzip() is None
        info=plistlib.loads(z.read("Payload/Madeira.app/Info.plist"))
        assert info['CFBundleIdentifier']=='io.v0idsys.play'
        assert info['CFBundleDisplayName']=='ARES'
        assert info['CFBundleShortVersionString']=='1.0.0'
        assert info['CFBundleSupportedPlatforms']==['iPhoneOS']
        assert info['CFBundleExecutable']=='Madeira'
        with z.open('Payload/Madeira.app/Madeira') as f:
            assert f.read(8)==bytes.fromhex('cffaedfe0c000001'), 'Not thin ARM64 iOS'
        if single:
            assert not any(any(p.endswith(('.appex','.app')) for p in path.split('/')[2:]) for path in z.namelist())
        for path in ['prefix-template.tar.gz','arm64ec-windows/xtajit64.dll','x86_64-vcruntime/vcruntime140.dll']:
            assert 'Payload/Madeira.app/'+path in z.namelist(), path
print("Both device IPAs and runtime resources verified; single-ID package has no embedded app or extension.")
PY
# Retain exact patched source and recursive submodule provenance. ARES changes
# are also available in the public overlay repository at GITHUB_SHA.
{
    echo "ARES overlay: ${GITHUB_SHA:-local}"
    git rev-parse HEAD
    git submodule status --recursive
    echo "Build command: tools/build-ipa.sh (Debug, iphoneos)"
} > release/SOURCE-PROVENANCE.txt
git ls-files -z --recurse-submodules > "$work/source-files"
# The build may have modified tracked source for compatibility; archive their actual contents.
COPYFILE_DISABLE=1 tar --null -T "$work/source-files" -cf - | gzip -1 | split -b 1900m - release/ares-source.tar.gz.part-
# Object and archive relinking inputs available on the final build runner.
find app/DerivedData/Build/Intermediates.noindex -type f \( -name '*.o' -o -name '*.a' -o -name '*.LinkFileList' -o -name '*.resp' -o -name '*.swiftmodule' \) -print0 > "$work/relink-files"
find app/Madeira FEX/build-ios toolchains -type f -name '*.a' -print0 >> "$work/relink-files"
test -s "$work/relink-files"
COPYFILE_DISABLE=1 tar --null -T "$work/relink-files" -cf - | gzip -1 | split -b 1900m - release/ares-relink.tar.gz.part-
cp COPYING LICENSE-EXCEPTION.md release/
cp docs/LICENSING.md release/UPSTREAM-LICENSING.md
(cd release && shasum -a 256 * > SHA256SUMS.txt)
