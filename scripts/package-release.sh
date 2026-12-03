#!/bin/bash
set -euo pipefail

repo_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
work_dir="$(mktemp -d "${TMPDIR:-/tmp}/cclean-release.XXXXXX")"
trap 'rm -rf "$work_dir"' EXIT

fail() {
    printf '%s\n' "$1" >&2
    exit 1
}

# Keep the first distribution on the architecture that has been tested.
xcodebuild \
    -project "$repo_dir/CClean.xcodeproj" -scheme CClean -configuration Release \
    -destination 'platform=macOS,arch=arm64' -derivedDataPath "$work_dir/DerivedData" \
    ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGN_IDENTITY=- build >&2

built_app="$work_dir/DerivedData/Build/Products/Release/DirPrism.app"
version="$(plutil -extract CFBundleShortVersionString raw "$built_app/Contents/Info.plist")"
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "Unexpected DirPrism version: $version"
archive="DirPrism-$version-macos-arm64.zip"
ditto -c -k --sequesterRsrc --keepParent "$built_app" "$work_dir/$archive"
unzip -tq "$work_dir/$archive" >&2
ditto -x -k "$work_dir/$archive" "$work_dir/verify"

app="$work_dir/verify/DirPrism.app"
[[ "$(lipo -archs "$app/Contents/MacOS/DirPrism")" == arm64 ]] || fail "Expected an arm64 app"
codesign --verify --deep --strict "$app"
signature="$(codesign -d --verbose=4 "$app" 2>&1)"
[[ "$signature" == *'(adhoc,runtime)'* ]] || fail "Expected ad hoc signing with Hardened Runtime"

signed_entitlements="$(codesign -d --xml --entitlements - "$app" 2>/dev/null | plutil -convert json -r -o - -)"
expected_entitlements="$(plutil -convert json -r -o - - <<'JSON'
{
  "com.apple.security.app-sandbox": true,
  "com.apple.security.files.user-selected.read-only": true
}
JSON
)"
[[ "$signed_entitlements" == "$expected_entitlements" ]] || fail "Unexpected release entitlements"

(
    cd "$work_dir"
    shasum -a 256 "$archive" > "$archive.sha256"
)
mkdir -p "$repo_dir/build"
output_dir="$(mktemp -d "$repo_dir/build/release.XXXXXX")"
mv "$work_dir/$archive" "$work_dir/$archive.sha256" "$output_dir/"
printf '%s\n' "$output_dir/$archive" "$output_dir/$archive.sha256"
