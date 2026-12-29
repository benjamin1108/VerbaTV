#!/bin/bash
# Usage: bash apple/Scripts/test-mobile.sh [phone|pad] [optional CoreSimulator device type identifier]
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
case "$1" in
  phone) type=${2:-com.apple.CoreSimulator.SimDeviceType.iPhone-17} ;;
  pad) type=${2:-com.apple.CoreSimulator.SimDeviceType.iPad-Pro-11-inch-M5-12GB} ;;
  *) exit 2 ;;
esac
work=$(mktemp -d)
sim=
cleanup() {
  if [[ -n "$sim" ]]; then
    xcrun simctl shutdown "$sim" >/dev/null 2>&1 || true
    xcrun simctl delete "$sim"
  fi
  rm -r "$work"
}
trap cleanup EXIT
runtime=$(xcrun simctl list runtimes | awk '/^iOS / && !/unavailable/ { id=$NF } END {print id}')
test -n "$runtime"
sim=$(xcrun simctl create "Verba mobile UI $1" "$type" "$runtime")
xcrun simctl boot "$sim"
xcodebuild -project apple/Verba.xcodeproj -scheme VerbaMobile -configuration Debug -jobs 3 \
  -destination "id=$sim" -derivedDataPath "$work/app" CODE_SIGN_IDENTITY=- build
xcrun simctl install "$sim" "$work/app/Build/Products/Debug-iphonesimulator/VerbaMobile.app"
xcodebuild -project apple/MobileUITests/Review.xcodeproj -scheme Review \
  -destination "id=$sim" -derivedDataPath "$work/ui" -parallel-testing-enabled NO test \
  > "$work/test.log" 2>&1 || {
    grep -E 'Review.swift:[0-9]+: error:|TEST FAILED|Test Case .* (passed|failed)' "$work/test.log" | cut -c1-180
    exit 1
  }
grep -E 'TEST SUCCEEDED|Test Case .* passed' "$work/test.log"
