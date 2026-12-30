#!/bin/bash
# Usage: bash apple/Scripts/package.sh tvos|ios OUTPUT_DIRECTORY
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
case "$1" in
  tvos)
    platform=tvOS
    sdk=appletvos
    scheme=VerbaTV
    app_id=dev.luma.verba.appletv
    ;;
  ios)
    platform=iOS
    sdk=iphoneos
    scheme=VerbaMobile
    app_id=dev.luma.verba.mobile
    ;;
  *) echo 'Expected tvos or ios' >&2; exit 2 ;;
esac
mkdir -p "$2"
out=$(cd "$2" && pwd)
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
if [[ "$1" == "ios" && -n "${VERBA_IOS_CLIENT_PREFIX:-}" ]]; then
  [[ "$VERBA_IOS_CLIENT_PREFIX" =~ ^[0-9]+-[a-z0-9]+$ ]]
  printf 'VERBA_IOS_CLIENT_PREFIX = %s\n' "$VERBA_IOS_CLIENT_PREFIX" > "$work/mobile.xcconfig"
  export XCODE_XCCONFIG_FILE="$work/mobile.xcconfig"
fi
xcodebuild -project apple/Verba.xcodeproj -scheme "$scheme" -configuration Release \
  -destination "generic/platform=$platform" -derivedDataPath "$work/build" \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO build
app="$work/build/Build/Products/Release-$sdk/$scheme.app"
read_info() { plutil -extract "$1" raw "$app/Info.plist"; }
test "$(read_info CFBundleIdentifier)" = "$app_id"
test "$(read_info DTPlatformName)" = "$sdk"
version=$(read_info CFBundleShortVersionString)
build=$(read_info CFBundleVersion)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ && "$build" =~ ^[0-9]+$ ]]
tag="$1-v$version"
if [[ "${GITHUB_REF_TYPE:-}" = tag && "$GITHUB_REF_NAME" != "$tag" ]]; then
  echo "Expected $tag from Info.plist" >&2
  exit 1
fi
if [[ "$1" == "ios" && -n "${VERBA_IOS_CLIENT_PREFIX:-}" ]]; then
  test "$(read_info GIDClientID)" = "$VERBA_IOS_CLIENT_PREFIX.apps.googleusercontent.com"
  test "$(read_info CFBundleURLTypes.0.CFBundleURLSchemes.0)" = "com.googleusercontent.apps.$VERBA_IOS_CLIENT_PREFIX"
fi
if [[ "$1" == "tvos" ]]; then
  cmp apple/TV/PhoneSetup/PhoneSetup.html "$app/PhoneSetup.html"
fi
test -z "$(find "$app" -iname '*oauth*.json' -o -name '*.p12' -o -name '*.pem')"
test ! -e "$app/embedded.mobileprovision"
test ! -e "$app/_CodeSignature"
test -x "$app/$scheme"
lipo "$app/$scheme" -verify_arch arm64
for font in jakarta_medium.ttf noto_sc_semibold.ttf; do
  cmp "smarttubetv/src/main/res/font/$font" "$app/$font"
done
cmp smarttubetv/src/main/res/drawable-nodpi/verba_preview.png "$app/verba_preview.png"
mkdir "$work/Payload"
ditto "$app" "$work/Payload/$scheme.app"
asset="Verba-TV-$platform-$version-unsigned.ipa"
ditto -c -k --keepParent --norsrc "$work/Payload" "$out/$asset"
unzip -tq "$out/$asset"
(cd "$out" && shasum -a 256 "$asset" > SHA256SUMS.txt)
printf 'tag=%s\nbuild=%s\nplatform=%s\nscheme=%s\n' "$tag" "$build" "$platform" "$scheme" >> "${GITHUB_OUTPUT:-/dev/stdout}"
