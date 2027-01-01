#!/bin/bash
# Run on an Android build host with the same android-json jar as verba-tests.
set -euo pipefail
cd "$(dirname "$0")/../.."
work=$(mktemp -d)
trap 'rm -r "$work"' EXIT
json=$(find "$HOME/.gradle/caches/modules-2/files-2.1/com.vaadin.external.google/android-json" -name 'android-json-0.0.20131108.vaadin1.jar' -print -quit)
test -f "$json"
javac -encoding UTF-8 -cp "$json" -d "$work" \
  smarttubetv/src/main/java/dev/luma/youtubetv/{CaptionCue,EnglishCaptions,SpeechCues,CaptionText,CaptionRhythm,CaptionReview,CaptionQuantities,CaptionWindow}.java \
  apple/Tests/AndroidReference.java
java -cp "$work:$json" dev.luma.youtubetv.AndroidReference "$@"
