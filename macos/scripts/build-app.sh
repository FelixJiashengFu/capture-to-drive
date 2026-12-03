#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin ]]; then
    echo "Build CaptureToDrive with Xcode or its command-line tools on macOS." >&2
    exit 1
fi

project="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
output="${1:-$project/../dist}"
mkdir -p "$output"
output="$(cd "$output" && pwd)"
app="$output/CaptureToDrive.app"
archive="$output/CaptureToDrive-macOS-universal.zip"
if [[ -e "$app" || -e "$archive" ]]; then
    echo "Choose an output folder without an existing CaptureToDrive app or archive." >&2
    exit 1
fi

scratch="$(mktemp -d "$output/.capture-build.XXXXXXXX")"
trap 'rm -rf -- "$scratch"' EXIT
package="$scratch/CaptureToDrive.app"
mkdir -p "$package/Contents/MacOS" "$package/Contents/Resources" "$scratch/AppIcon.iconset"

for arch in arm64 x86_64; do
    flags=(--package-path "$project" --scratch-path "$project/.build/$arch" --configuration release --arch "$arch")
    swift build "${flags[@]}"
    bin_path="$(swift build "${flags[@]}" --show-bin-path)"
    cp "$bin_path/CaptureToDrive" "$scratch/CaptureToDrive-$arch"
done
xcrun lipo -create "$scratch/CaptureToDrive-arm64" "$scratch/CaptureToDrive-x86_64" \
    -output "$package/Contents/MacOS/CaptureToDrive"
for arch in arm64 x86_64; do
    xcrun lipo "$package/Contents/MacOS/CaptureToDrive" -verify_arch "$arch"
done
chmod 755 "$package/Contents/MacOS/CaptureToDrive"

for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$project/Resources/AppIcon.png" \
        --out "$scratch/AppIcon.iconset/icon_${size}x${size}.png" >/dev/null
    retina=$((size * 2))
    sips -z "$retina" "$retina" "$project/Resources/AppIcon.png" \
        --out "$scratch/AppIcon.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$scratch/AppIcon.iconset" -o "$package/Contents/Resources/AppIcon.icns"
cp "$project/Resources/Info.plist" "$package/Contents/Info.plist"
plutil -lint "$package/Contents/Info.plist"
codesign --force --sign - "$package"
codesign --verify --strict "$package"

ditto -c -k --sequesterRsrc --keepParent "$package" "$scratch/CaptureToDrive-macOS-universal.zip"
mv "$package" "$app"
mv "$scratch/CaptureToDrive-macOS-universal.zip" "$archive"
echo "$archive"
