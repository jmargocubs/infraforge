#!/bin/sh
# Builds an unsigned device IPA for sideload signing. No simulator. Publishes nothing.
set -eu
cd "$(dirname "$0")/.."
xcodegen generate --quiet
mkdir -p artifacts
log=artifacts/build.log
if ! xcodebuild -project InfraForgeProbe.xcodeproj -scheme InfraForgeProbe -configuration Release \
    -destination 'generic/platform=iOS' -jobs 2 CODE_SIGNING_ALLOWED=NO build >"$log" 2>&1; then
    grep -E 'error:|BUILD FAILED' "$log" | head -30 >&2
    exit 1
fi
products=$(xcodebuild -project InfraForgeProbe.xcodeproj -scheme InfraForgeProbe -configuration Release \
    -destination 'generic/platform=iOS' -showBuildSettings 2>/dev/null |
    awk -F' = ' '/ TARGET_BUILD_DIR =/{print $2; exit}')
stage=$(mktemp -d)
mkdir "$stage/Payload"
cp -R "$products/InfraForgeProbe.app" "$stage/Payload/"
version=$(plutil -extract CFBundleShortVersionString raw "$stage/Payload/InfraForgeProbe.app/Info.plist")
build=$(plutil -extract CFBundleVersion raw "$stage/Payload/InfraForgeProbe.app/Info.plist")
ipa="$PWD/artifacts/InfraForgeProbe-$version-b$build-unsigned.ipa"
[ ! -e "$ipa" ] || { echo "Refusing to overwrite $ipa: bump CURRENT_PROJECT_VERSION." >&2; exit 1; }
(cd "$stage" && zip -qry "$ipa" Payload)
shasum -a 256 "$ipa"
rm -r "${stage:?}"
