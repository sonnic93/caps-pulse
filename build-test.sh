#!/bin/bash
# Builds a QA copy that takes the limit from a script instead of the real Codex.
# Usage: ./build-test.sh /path/to/fake-codex-script
# Then: open "build/Caps Pulse Limit Test.app"
set -euo pipefail
cd "$(dirname "$0")"
FAKE="${1:?path to the fake codex script}"
./build.sh >/dev/null
SRC="build/Caps Pulse Limit.app"
DST="build/Caps Pulse Limit Test.app"
rm -rf "$DST"; cp -R "$SRC" "$DST"
python3 - "$DST/Contents/Info.plist" <<'PY'
import plistlib,sys
p=sys.argv[1]
with open(p,'rb') as f: d=plistlib.load(f)
d['CFBundleIdentifier']='local.caps-pulse-limit-test'
d['CFBundleName']='Caps Pulse Limit Test'
d['CFBundleDisplayName']='Caps Pulse Limit Test'
d['CFBundleExecutable']='CapsPulseTest'
with open(p,'wb') as f: plistlib.dump(d,f)
PY
cat > "$DST/Contents/MacOS/CapsPulseTest" <<WRAP
#!/bin/bash
CAPS_PULSE_CODEX="$FAKE" exec "\$(dirname "\$0")/CapsPulse" "\$@"
WRAP
chmod +x "$DST/Contents/MacOS/CapsPulseTest"
codesign --force --sign - "$DST" >/dev/null
echo "Built $DST (reads from $FAKE)"
