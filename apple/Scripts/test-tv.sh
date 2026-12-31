#!/bin/bash
# Isolated UI acceptance. Usage: bash apple/Scripts/test-tv.sh playback|continuous|chapter|buffered|refused|controls|pairing|home|delayed|pages|deep|player-channel|creator|subscription|duplicate|about|search|related|preview|models|login [DEVICE_CLIENT_FILE]
set -euo pipefail
umask 077
cd "$(dirname "$0")/../.."
conditions=DEBUG
case "$1" in
  playback) scenario=testColdPlayback ;;
  continuous) scenario=testContinuousLecture ;;
  chapter) scenario=testChapterJump ;;
  buffered) scenario=testBufferedChapter ;;
  refused) scenario=testUnavailableChapterPreservesPlayback ;;
  controls) scenario=testControlSwitch; conditions="DEBUG VERBA_PLAYER_QA" ;;
  pairing) scenario=testPhonePrompt ;;
  home) scenario=testHomePublic ;;
  delayed) scenario=testHomeSlow ;;
  pages) scenario=testHomePagedChannel ;;
  deep) scenario=testHomeDeepChannel ;;
  player-channel) scenario=testHomePlayerChannel ;;
  creator) scenario=testHomeCreator ;;
  subscription) scenario=testHomeUnknownSubscription ;;
  duplicate) scenario=testHomeRepeated ;;
  about) scenario=testHomeAbout ;;
  search) scenario=testHomeSearchFromVideo ;;
  related) scenario=testHomeRelatedPanel; conditions="DEBUG VERBA_PLAYER_QA" ;;
  preview) scenario=testHomeStudioPreview ;;
  models) scenario=testHomeModelScroll ;;
  login) scenario=testSignIn; test -f "$2" ;;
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
runtime=$(xcrun simctl list runtimes | awk '/^tvOS / && !/unavailable/ { id=$NF } END {print id}')
type=$(xcrun simctl list devicetypes | awk '/Apple TV 4K.*1080p/ && !id { id=$NF } END { gsub(/[()]/, "", id); print id }')
test -n "$runtime" && test -n "$type"
sim=$(xcrun simctl create "Verba UI $scenario" "$type" "$runtime")
xcrun simctl boot "$sim"
xcodebuild -project apple/Verba.xcodeproj -scheme VerbaTV -configuration Debug \
  -destination "id=$sim" -derivedDataPath "$work/app" CODE_SIGN_IDENTITY=- SWIFT_ACTIVE_COMPILATION_CONDITIONS="$conditions" build
xcrun simctl install "$sim" "$work/app/Build/Products/Debug-appletvsimulator/VerbaTV.app"
if [[ "$scenario" == testSignIn ]]; then
  data=$(xcrun simctl get_app_container "$sim" dev.luma.verba.appletv data)
  mkdir -p "$data/Library/Caches"
  install -m 600 "$2" "$data/Library/Caches/verba-oauth-inbox.json"
fi
# Keep the XCTest result bundle and automatic screen recording private.
xcodebuild -project apple/UITests/Review.xcodeproj -scheme Review \
  -destination "id=$sim" -derivedDataPath "$work/ui" -parallel-testing-enabled NO \
  -only-testing:"Review/Review/$scenario" test > "$work/test.log" 2>&1 || {
    grep -E 'Review.swift:[0-9]+: error:|TEST FAILED' "$work/test.log" | cut -c1-180
    exit 1
  }
grep 'TEST SUCCEEDED' "$work/test.log"
