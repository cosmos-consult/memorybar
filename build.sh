#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")" && pwd)"
app_dir="$HOME/Applications"
app="$app_dir/MemoryBar.app"
legacy_app="$app_dir/Память Mac.app"
if [[ ! -e "$app" && -e "$legacy_app" ]]; then
    app="$legacy_app"
fi
staging="$(mktemp -d /private/tmp/memorybar-build.XXXXXX)"
trap 'rm -rf "$staging"' EXIT
bundle="$staging/MemoryBar.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
mkdir -p "$app_dir"
/bin/cp "$project_dir/LICENSE" "$bundle/Contents/Resources/LICENSE"
/bin/cp -R "$project_dir/Resources/"*.lproj "$bundle/Contents/Resources/"

cat > "$bundle/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleIdentifier</key><string>local.memorybar.monitor</string>
    <key>CFBundleName</key><string>MemoryBar</string>
    <key>CFBundleDisplayName</key><string>MemoryBar</string>
    <key>CFBundleExecutable</key><string>MemoryBar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.5</string>
    <key>CFBundleVersion</key><string>6</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

sdk="$(/usr/bin/xcrun --sdk macosx --show-sdk-path)"
machine="$(/usr/bin/uname -m)"
/usr/bin/xcrun --sdk macosx swiftc -swift-version 5 -O -sdk "$sdk" -target "$machine-apple-macosx14.0" \
    "$project_dir"/Sources/*.swift -o "$bundle/Contents/MacOS/MemoryBar"
/usr/bin/plutil -lint "$bundle/Contents/Info.plist"
/usr/bin/xattr -cr "$bundle"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict "$bundle"

if [[ -e "$app" ]]; then
    [[ -d "$app" && ! -L "$app" ]] || { echo "Unexpected app path: $app" >&2; exit 1; }
    bundle_id="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")"
    [[ "$bundle_id" == local.memorybar.monitor ]] || { echo "Different app already exists: $app" >&2; exit 1; }
    /bin/mv "$app" "$staging/previous.app"
    if ! /bin/mv "$bundle" "$app"; then
        /bin/mv "$staging/previous.app" "$app"
        exit 1
    fi
else
    /bin/mv "$bundle" "$app"
fi
/usr/bin/codesign --verify --strict "$app"

printf '%s\n' "$app"
