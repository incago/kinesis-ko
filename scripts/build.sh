#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

# The local pin survives cleaning .build and dist. Keep explicit distribution
# signatures separate from the local Apple Development build.
pin_file=local/signing-identity
if [[ "${KINESIS_PUBLIC_BUILD:-0}" == 1 ]]; then
    signing_identity="-"
elif [[ -f "$pin_file" && "${KINESIS_SIGNING_IDENTITY:-}" != "Developer ID Application:"* ]]; then
    signing_identity=$(<"$pin_file")
    if [[ ! "$signing_identity" =~ ^[A-F0-9]{40}$ ]] ||
       ! security find-identity -v -p codesigning | awk -v pin="$signing_identity" '
           $2 == pin && /"Apple Development:/ { found = 1 }
           END { exit !found }
       '; then
        echo "Pinned Apple Development identity unavailable. Check $pin_file and the login keychain." >&2
        exit 1
    fi
    if [[ -n "${KINESIS_SIGNING_IDENTITY:-}" && "$KINESIS_SIGNING_IDENTITY" != "-" && "$KINESIS_SIGNING_IDENTITY" != "$signing_identity" ]]; then
        echo "Signing identity conflicts with $pin_file." >&2
        exit 1
    fi
else
    signing_identity="${KINESIS_SIGNING_IDENTITY:-}"
    if [ -z "$signing_identity" ]; then
        signing_identity=$(security find-identity -v -p codesigning | awk '
            /"Apple Development:/ { count++; identity = $2 }
            END { print (count == 1 ? identity : "-") }
        ')
    fi
fi
if [[ "${1:-}" == --check-signing ]]; then
    printf 'Signing identity: %s\n' "$signing_identity"
    exit 0
fi

output_dir="$PWD/dist"
# Package a candidate without replacing or quitting the connected app.
if [[ "${1:-}" == --stage-only ]]; then output_dir="$output_dir/preview"; fi
app_path="$output_dir/Kinesis.app"
if pgrep -f "^$app_path/Contents/MacOS/Kinesis$" >/dev/null; then
    printf 'quit kinesis before rebuilding.\n' >&2
    exit 1
fi

build_args=(-c release --arch arm64 --arch x86_64 -Xswiftc -warnings-as-errors)
# --dev (or KINESIS_DEV=1) makes a dev build: the same app with experiments and
# developer tools compiled in, such as the practice lab. Releases leave them out.
if [ "${1:-}" = --dev ]; then KINESIS_DEV=1; fi
if [ "${KINESIS_DEV:-}" = 1 ]; then build_args+=(-Xswiftc -DKINESIS_DEV); fi
binary_dir=$(swift build "${build_args[@]}" --show-bin-path)
# SwiftPM can retain removed resources in an existing bundle.
if [ -d "$binary_dir/Kinesis_Kinesis.bundle" ]; then
    rm -r "$binary_dir/Kinesis_Kinesis.bundle"
fi
swift build "${build_args[@]}"

mkdir -p "$output_dir" .build/tools
stage_dir=$(mktemp -d "$output_dir/.package.XXXXXX")
staged_app="$stage_dir/Kinesis.app"
cleanup() {
    if [ -d "$stage_dir/previous.app" ] && [ ! -e "$app_path" ]; then
        mv "$stage_dir/previous.app" "$app_path"
    fi
    rm -r "$stage_dir"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir -p "$staged_app/Contents/MacOS" "$staged_app/Contents/Resources"
cp "$binary_dir/Kinesis" "$staged_app/Contents/MacOS/Kinesis"
cp -R "$binary_dir/Kinesis_Kinesis.bundle" "$staged_app/Contents/Resources/"
cp -R Packaging/ko.lproj Packaging/en.lproj "$staged_app/Contents/Resources/"
cp Packaging/Info.plist "$staged_app/Contents/Info.plist"
# A dev build keeps the bundle ID, so it shares settings and the band's pairing,
# and shows as "Kinesis Dev" in Spotlight and the menu bar.
if [ "${KINESIS_DEV:-}" = 1 ]; then
    plutil -replace CFBundleName -string "Kinesis Dev" "$staged_app/Contents/Info.plist"
    plutil -replace CFBundleDisplayName -string "Kinesis Dev" "$staged_app/Contents/Info.plist"
fi
cp LICENSE "$staged_app/Contents/Resources/LICENSE"
cp Packaging/LICENSE-band-core "$staged_app/Contents/Resources/"
swiftc -parse-as-library Sources/Kinesis/KinesisMark.swift scripts/export-icon.swift -o .build/tools/export-icon
.build/tools/export-icon "$stage_dir/Kinesis.iconset"
iconutil -c icns "$stage_dir/Kinesis.iconset" -o "$staged_app/Contents/Resources/Kinesis.icns"

if [[ "${KINESIS_PUBLIC_BUILD:-0}" == 1 ]]; then
    # SwiftPM's Mach-O debug map can include absolute paths to local object files.
    executable="$staged_app/Contents/MacOS/Kinesis"
    strip -S -x "$executable"
    if LC_ALL=C grep -aE '/(Users|home|private/var/folders|Volumes)/' "$executable" >/dev/null; then
        echo "Public build contains a local path. Stopping before packaging." >&2
        exit 1
    fi
fi
codesign --force --options runtime --sign "$signing_identity" "$staged_app"
codesign --verify --deep --strict "$staged_app"
# Some Xcode versions parse the second architecture as another input file.
for arch in arm64 x86_64; do
    lipo "$staged_app/Contents/MacOS/Kinesis" -verify_arch "$arch"
done
plutil -lint "$staged_app/Contents/Info.plist"

if [ -e "$app_path" ]; then mv "$app_path" "$stage_dir/previous.app"; fi
mv "$staged_app" "$app_path"
printf '\nBuilt %s\n' "$app_path"
