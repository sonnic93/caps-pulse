#!/bin/bash
# Builds "Caps Pulse Limit.app" from Sources/ into build/.
# Needs only the Command Line Tools (swiftc, iconutil).
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Caps Pulse Limit.app"
RES="$APP/Contents/Resources"
TOOLS=/Library/Developer/CommandLineTools

rm -rf build
mkdir -p "$APP/Contents/MacOS" "$RES"

# SwiftUI's @State macro plugin is not in the Command Line Tools, so the
# sources avoid @State; the rest compiles with plain swiftc.
swiftc -O -whole-module-optimization \
    -target arm64-apple-macos26.0 \
    -o "$APP/Contents/MacOS/CapsPulse" \
    Sources/*.swift

python3 - <<'PY'
import plistlib
with open('Info.plist','rb') as f: p = plistlib.load(f)
p['CFBundleName'] = 'Caps Pulse Limit'
p['CFBundleDisplayName'] = 'Caps Pulse Limit'
p['CFBundleIdentifier'] = 'local.caps-pulse-limit'
p['CFBundleShortVersionString'] = '1.2.0'
p['CFBundleVersion'] = '1'
with open('build/Caps Pulse Limit.app/Contents/Info.plist','wb') as f: plistlib.dump(p, f)
PY

# Icon: a simple PNG rendered here, then compiled to .icns with iconutil.
python3 - <<'PY'
import zlib, struct
w=h=512
def chunk(t,d): return struct.pack('>I',len(d))+t+d+struct.pack('>I',zlib.crc32(t+d)&0xffffffff)
rows=[]
for y in range(h):
    row=bytearray([0])
    for x in range(w):
        r=90; cx=min(max(x,r),w-r); cy=min(max(y,r),h-r)
        inside=(x-cx)**2+(y-cy)**2<=r*r and 20<=x<w-20 and 20<=y<h-20
        if inside:
            t=y/h
            col=[int(20+14*t),int(22+16*t),int(28+18*t)]
            if (x-256)**2+(y-256)**2<=63*63: col=[120,255,0]
            row+=bytes(col+[255])
        else:
            row+=bytes([0,0,0,0])
    rows.append(bytes(row))
png=b'\x89PNG\r\n\x1a\n'+chunk(b'IHDR',struct.pack('>IIBBBBB',w,h,8,6,0,0,0))+chunk(b'IDAT',zlib.compress(b''.join(rows),9))+chunk(b'IEND',b'')
open('build/icon.png','wb').write(png)
PY
rm -rf build/AppIcon.iconset && mkdir -p build/AppIcon.iconset
for s in 16 32 128 256; do
  sips -z $s $s build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}.png >/dev/null
  sips -z $((s*2)) $((s*2)) build/icon.png --out build/AppIcon.iconset/icon_${s}x${s}@2x.png >/dev/null
done
iconutil -c icns build/AppIcon.iconset -o "$RES/AppIcon.icns"
rm -rf build/AppIcon.iconset build/icon.png

# Ad-hoc signature, so the bundle runs on this Mac.
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"

# Dev/QA build: same sources, but reads the limit from a fake binary so both
# states can be seen without waiting for the real reset:
#   ./build.sh test <fake-codex> ; open "build/Caps Pulse Limit Test.app"
# The fake binary just has to answer two JSON-RPC lines (see README).
