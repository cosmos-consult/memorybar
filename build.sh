#!/bin/bash
set -euo pipefail

project_dir="$(cd "$(dirname "$0")" && pwd)"
app_dir="$HOME/Applications"
bundle_identifier=local.memorybar.monitor
install_lock="$app_dir/.memorybar-install.lock"
staging=""
installed=false
installing_new_app=false

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

cleanup() {
    local status=$?
    local backup="$staging/previous-contents"
    if [[ -n "$staging" && "$installed" == false ]]; then
        if [[ -d "$backup" ]]; then
            if [[ -e "$app/Contents" ]] && ! /bin/mv "$app/Contents" "$staging/failed-contents"; then
                printf 'Could not move the failed update. Previous contents are at %s\n' "$backup" >&2
                staging=""
            elif ! /bin/mv "$backup" "$app/Contents"; then
                printf 'Could not restore the previous version. Previous contents are at %s\n' "$backup" >&2
                staging=""
            fi
        elif [[ "$installing_new_app" == true && ! -e "$bundle" && -d "$app" ]]; then
            /bin/mv "$app" "$bundle" || printf 'Could not remove the failed installation at %s\n' "$app" >&2
        fi
    fi
    if [[ -n "$staging" ]]; then /bin/rm -rf -- "$staging"; fi
    /bin/rmdir "$install_lock"
    return "$status"
}

/bin/mkdir -p "$app_dir"
/bin/mkdir "$install_lock" || fail "Could not acquire the install lock: $install_lock"
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

app="$app_dir/MemoryBar.app"
legacy_app="$app_dir/Память Mac.app"
if [[ ! -e "$app" && ! -L "$app" && ( -e "$legacy_app" || -L "$legacy_app" ) ]]; then
    app="$legacy_app"
fi
if [[ -e "$app" || -L "$app" ]]; then
    [[ -d "$app" && ! -L "$app" ]] || fail "Expected an application directory: $app"
    [[ -d "$app/Contents" && ! -L "$app/Contents" ]] || fail "Expected a Contents directory: $app"
    existing_identifier="$(/usr/bin/plutil -extract CFBundleIdentifier raw "$app/Contents/Info.plist")" ||
        fail "Could not read the app identifier: $app"
    [[ "$existing_identifier" == "$bundle_identifier" ]] || fail "A different app already exists: $app"
fi

staging="$(/usr/bin/mktemp -d "$app_dir/.memorybar-build.XXXXXX")"
bundle="$staging/MemoryBar.app"
/bin/mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
/bin/cp "$project_dir/LICENSE" "$bundle/Contents/Resources/LICENSE"
/bin/cp -R "$project_dir/Sources/Resources/"*.lproj "$bundle/Contents/Resources/"

cat > "$bundle/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleIdentifier</key><string>$bundle_identifier</string>
    <key>CFBundleName</key><string>MemoryBar</string>
    <key>CFBundleDisplayName</key><string>MemoryBar</string>
    <key>CFBundleExecutable</key><string>MemoryBar</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>1.6</string>
    <key>CFBundleVersion</key><string>7</string>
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
/usr/bin/plutil -lint "$bundle/Contents/Info.plist" >&2
/usr/bin/xattr -cr "$bundle"
/usr/bin/codesign --force --sign - "$bundle"
/usr/bin/codesign --verify --strict "$bundle"

if [[ -d "$app" ]]; then
    # Keep the application directory so macOS Login Item bookmarks still resolve to it.
    /bin/mv "$app/Contents" "$staging/previous-contents"
    /bin/mv "$bundle/Contents" "$app/Contents"
else
    installing_new_app=true
    /bin/mv "$bundle" "$app"
fi
/usr/bin/codesign --verify --strict "$app"
installed=true

printf '%s\n' "$app"
