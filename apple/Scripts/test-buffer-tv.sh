#!/bin/bash
# Run a 30-minute silent pattern through the tvOS app in an isolated simulator.
# The source tree, signing configuration, paired devices and user accounts are untouched.
set -euo pipefail
umask 077
mkdir -p "${1:?work folder required}"
work=$(cd "$1" && pwd)
cd "$(dirname "$0")/../.."
mode=${2:-wave}
[[ "$mode" == "wave" || "$mode" == "roaming" || "$mode" == "shared" ]] || exit 2
result=$(mktemp -d "$work/tvos-$mode.XXXXXX")
echo "Results saved in $result"
python3 apple/Benchmarks/fixture.py "$work/source"
if [[ $mode == shared ]]; then python3 apple/Benchmarks/fixture.py --low "$work/low"; fi
sim=
cleanup() {
  if [[ -n "$sim" ]]; then
    xcrun simctl shutdown "$sim" >/dev/null 2>&1 || true
    xcrun simctl delete "$sim"
  fi
}
trap cleanup EXIT
runtime=$(xcrun simctl list runtimes | awk '/^tvOS / && !/unavailable/ { id=$NF } END {print id}')
type=$(xcrun simctl list devicetypes | awk '/Apple TV 4K.*1080p/ && !id { id=$NF } END { gsub(/[()]/, "", id); print id }')
test -n "$runtime" && test -n "$type"
root=smarttubetv/src/main
fonts=$root/res/font
mkdir -p "$result/$root"/{assets,res/drawable-nodpi}
cp -R "$root/assets/font-licenses" "$result/$root/assets/"
cp "$root/res/drawable-nodpi/verba_preview.png" "$result/$root/res/drawable-nodpi/"
mkdir -p "$result/apple" "$result/$fonts"
cp "$fonts"/{jakarta_medium,noto_sc_semibold}.ttf "$result/$fonts/"
cp -R apple/{Verba.xcodeproj,Core,TV,UI,TV-Info.plist,Mobile.xcconfig} "$result/apple"
cp apple/Benchmarks/Lab.swift "$result/apple/TV/Player/PlayerAcceptance.swift"
shasum -a 256 apple/Core/Player/*.swift apple/UI/Player/PlaybackSurface.swift >"$result/sources.sha256"
xcodebuild -project "$result/apple/Verba.xcodeproj" -scheme VerbaTV -configuration Debug -jobs 2 ARCHS="$(uname -m)" \
  -destination 'generic/platform=tvOS Simulator' -derivedDataPath "$result/build" CODE_SIGN_IDENTITY=- \
  SWIFT_ACTIVE_COMPILATION_CONDITIONS='DEBUG VERBA_PLAYER_QA STREAM_LAB' build >"$result/build.log" 2>&1
(cd "$result" && shasum -a 256 -c sources.sha256)
sim=$(xcrun simctl create "Verba buffer test" "$type" "$runtime")
xcrun simctl boot "$sim"
bundle=dev.luma.verba.appletv
xcrun simctl install "$sim" "$result/build/Build/Products/Debug-appletvsimulator/VerbaTV.app"
cache="$(xcrun simctl get_app_container "$sim" "$bundle" data)/Library/Caches"
mkdir -p "$cache"
cp -R "$work/source" "$cache/"
if [[ $mode == shared ]]; then cp -R "$work/low" "$cache/"; fi
xcrun simctl launch "$sim" "$bundle" --verba-buffer-qa "--$mode"
for i in {1..390}; do
  sleep 5
  if [[ ! -f "$cache/verba-lab.log" ]]; then
    if [[ $i -gt 12 ]]; then echo "No samples received" >&2; exit 1; fi
    continue
  fi
  cp "$cache/verba-lab.log" "$result/events.log"
  if grep -Eq ' (fatal|complete)$' "$result/events.log"; then break; fi
done
status=0
python3 apple/Benchmarks/analyze.py "$result/events.log" --csv "$result/batches.csv" \
  >"$result/summary.json" || status=1
cat "$result/summary.json"
exit "$status"
