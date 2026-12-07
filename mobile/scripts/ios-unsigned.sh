#!/usr/bin/env bash
# Builds an UNSIGNED IOS IPA (arm64 device slice) for re-signing with an enterprise
# certificate. Run on macOS (the CI runner), from anywhere; the script finds mobile/.
#
#   bash mobile/scripts/ios-unsigned.sh
#
# Output:
#   mobile/ios/build/unsigned/DSBot-unsigned.ipa     Payload/DSBot.app, no signature
#   mobile/ios/build/unsigned/DSBot-dSYMs.zip        dSYMs from the archive
#   mobile/ios/build/unsigned/manifest.txt           bundle id, version, arch, plist keys, sha256
#
# Environment (all optional):
#   DS_BOT_IOS_BUNDLE_ID         override ios.bundleIdentifier in mobile/app.json before prebuild
#   DS_BOT_IOS_BUILD_NUMBER      override CFBundleVersion (default: ds-bot/package.json version)
#   DS_BOT_IOS_OUT_DIR           output directory (default: mobile/ios/build/unsigned)
#   DS_BOT_IOS_XCODE_MIN_MAJOR   minimum Xcode major version (default: 26)
#   DS_BOT_IOS_SKIP_POD_INSTALL  set 1 to skip `pod install` (a warm Pods/ directory)
#
# Why not `xcodebuild -exportArchive`: exportArchive requires a signing identity, so an
# unsigned build cannot be exported. The archive is packaged by hand into Payload/ instead.
# docs: 笔记/代码核查.md in the packaging workspace.
set -euo pipefail

here=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cd "$here"

out_dir=${DS_BOT_IOS_OUT_DIR:-"$here/ios/build/unsigned"}
xcode_min=${DS_BOT_IOS_XCODE_MIN_MAJOR:-26}

log() { printf 'ios-unsigned: %s\n' "$*"; }
die() { printf 'ios-unsigned: %s\n' "$*" >&2; exit 1; }

[ "$(uname -s)" = "Darwin" ] || die "this script needs macOS; run it on the macos runner"
command -v xcodebuild >/dev/null 2>&1 || die "xcodebuild is not installed"

xcode_version=$(xcodebuild -version | awk 'NR==1 { print $2 }')
xcode_major=${xcode_version%%.*}
case "$xcode_major" in
  ''|*[!0-9]*) die "cannot read the Xcode version from: $xcode_version" ;;
esac
[ "$xcode_major" -ge "$xcode_min" ] || die "Xcode $xcode_version is older than the required $xcode_min.x for Expo SDK 58 / RN 0.88; pin a newer runner label (for example macos-26) and rerun"
log "Xcode $xcode_version at $(xcode-select -p)"

if [ -n "${DS_BOT_IOS_BUNDLE_ID:-}" ]; then
  log "setting ios.bundleIdentifier to $DS_BOT_IOS_BUNDLE_ID"
  DS_BOT_IOS_BUNDLE_ID="$DS_BOT_IOS_BUNDLE_ID" node -e '
    const fs = require("fs");
    const path = "app.json";
    const config = JSON.parse(fs.readFileSync(path, "utf8"));
    config.expo.ios = { ...config.expo.ios, bundleIdentifier: process.env.DS_BOT_IOS_BUNDLE_ID };
    fs.writeFileSync(path, JSON.stringify(config, null, 2) + "\n");
  '
fi

log "generating the iOS project"
npx expo prebuild --platform ios --no-install --clean

if [ "${DS_BOT_IOS_SKIP_POD_INSTALL:-0}" = "1" ]; then
  log "skipping pod install (DS_BOT_IOS_SKIP_POD_INSTALL=1)"
else
  log "installing CocoaPods"
  ( cd ios && pod install )
fi

plist=$(ls -d ios/*/Info.plist 2>/dev/null | grep -v '^ios/Pods/' | head -1 || true)
[ -n "$plist" ] || die "no ios/*/Info.plist after prebuild"

# CODE_SIGNING_ALLOWED=NO leaves no entitlements in the product, so nothing about camera,
# photos or Face ID is carried by a signature. What must be present is the usage string in
# Info.plist: without it iOS kills the app on the first camera / photo / Face ID call after
# the enterprise re-sign. expo-camera is declared in app.json plugins, so camera text comes
# from prebuild; expo-image-picker and expo-local-authentication are installed but not
# declared, so their keys are added here.
ensure_usage_string() {
  key=$1
  value=$2
  if plutil -extract "$key" raw -o - "$plist" >/dev/null 2>&1; then
    log "Info.plist keeps $key"
  else
    plutil -insert "$key" -string "$value" "$plist"
    log "Info.plist gains $key"
  fi
}
ensure_usage_string NSCameraUsageDescription "DS Bot uses the camera to scan the pairing code that your computer shows."
ensure_usage_string NSPhotoLibraryUsageDescription "DS Bot opens your photo library so you can attach a picture to a message."
ensure_usage_string NSFaceIDUsageDescription "DS Bot uses Face ID to unlock the actions that hand out secrets."

for key in NSCameraUsageDescription NSPhotoLibraryUsageDescription NSFaceIDUsageDescription CFBundleIdentifier; do
  plutil -extract "$key" raw -o - "$plist" >/dev/null 2>&1 || die "$plist has no $key"
done
log "usage strings ready in $plist"

log "archiving for the device architecture (unsigned)"
rm -rf ios/build/DSBot.xcarchive
xcodebuild -workspace ios/DSBot.xcworkspace -scheme DSBot -configuration Release \
  -sdk iphoneos -destination 'generic/platform=iOS' \
  -archivePath ios/build/DSBot.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" EXPANDED_CODE_SIGN_IDENTITY="" \
  archive

app=$(ls -d ios/build/DSBot.xcarchive/Products/Applications/*.app 2>/dev/null | head -1 || true)
[ -n "$app" ] || die "no .app in ios/build/DSBot.xcarchive/Products/Applications"
log "archived app: $app"

binary="$app/$(basename "$app" .app)"
[ -f "$binary" ] || die "no executable at $binary"
archs=$(lipo -archs "$binary")
case " $archs " in
  *" x86_64 "*|*" i386 "*) die "the product carries a simulator slice ($archs); a device build must be arm64 only" ;;
esac
log "architectures: $archs"
[ -f "$app/main.jsbundle" ] || log "warning: no main.jsbundle in the app; check the Bundle React Native code phase"

log "packaging Payload/"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir -p "$stage/Payload"
ditto "$app" "$stage/Payload/$(basename "$app")"
# A signature left over from the archive would make the re-sign fail or be ignored.
find "$stage/Payload" -name '_CodeSignature' -type d -prune -exec rm -rf {} + || true
find "$stage/Payload" -name '*.mobileprovision' -delete || true

mkdir -p "$out_dir"
ipa="$out_dir/DSBot-unsigned.ipa"
rm -f "$ipa"
ditto -c -k --sequesterRsrc --keepParent "$stage/Payload" "$ipa"
log "wrote $ipa"

dSYMs=ios/build/DSBot.xcarchive/dSYMs
if [ -d "$dSYMs" ]; then
  rm -f "$out_dir/DSBot-dSYMs.zip"
  ditto -c -k --keepParent "$dSYMs" "$out_dir/DSBot-dSYMs.zip"
  log "wrote $out_dir/DSBot-dSYMs.zip"
fi

bundle_id=$(plutil -extract CFBundleIdentifier raw -o - "$stage/Payload/$(basename "$app")/Info.plist")
short_version=$(plutil -extract CFBundleShortVersionString raw -o - "$stage/Payload/$(basename "$app")/Info.plist")
build_number=$(plutil -extract CFBundleVersion raw -o - "$stage/Payload/$(basename "$app")/Info.plist")
min_os=$(plutil -extract MinimumOSVersion raw -o - "$stage/Payload/$(basename "$app")/Info.plist" 2>/dev/null || echo unknown)

{
  echo "file: DSBot-unsigned.ipa"
  echo "sha256: $(shasum -a 256 "$ipa" | awk '{ print $1 }')"
  echo "bytes: $(wc -c < "$ipa" | tr -d ' ')"
  echo "bundle id: $bundle_id"
  echo "short version: $short_version"
  echo "build number: $build_number"
  echo "minimum iOS: $min_os"
  echo "architectures: $archs"
  echo "signed: no (re-sign with the enterprise certificate before installing)"
  echo "xcode: $xcode_version"
  echo
  echo "usage strings:"
  for key in NSCameraUsageDescription NSPhotoLibraryUsageDescription NSFaceIDUsageDescription; do
    printf '  %s = %s\n' "$key" "$(plutil -extract "$key" raw -o - "$stage/Payload/$(basename "$app")/Info.plist")"
  done
} > "$out_dir/manifest.txt"

cat "$out_dir/manifest.txt"
log "done: $ipa"
