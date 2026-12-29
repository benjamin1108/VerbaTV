#!/bin/bash
set -eu
cd "$(dirname "$0")"
classes=$(mktemp -d)
trap 'rm -rf "$classes"' EXIT
json=$(find "$HOME/.gradle/caches/modules-2/files-2.1/com.vaadin.external.google/android-json" -name 'android-json-0.0.20131108.vaadin1.jar' 2>/dev/null | head -1)
if [ -z "$json" ]; then
    json="$classes/android-json.jar"
    curl -fLsS "https://repo.maven.apache.org/maven2/com/vaadin/external/google/android-json/0.0.20131108.vaadin1/android-json-0.0.20131108.vaadin1.jar" -o "$json"
fi
cp="$classes:$json:$ANDROID_HOME/platforms/android-34/android.jar"
base=../src/main/java/dev/luma
javac -encoding UTF-8 -cp "$cp" -d "$classes" fixtures/*.java "$base"/youtubetv/{CaptionCache,CaptionText,CaptionBatch,CaptionAudit,CaptionCue,TranslationService,TranslationSettings,ModelDirectory,EnglishCaptions,CaptionTranslator,CaptionRefiner,SpeechCues}.java ../../common/src/main/java/dev/luma/verba/updates/ReleaseInfo.java ../../exoplayer-amzn-2.10.6/library/core/src/main/java/com/google/android/exoplayer2/util/ShieldVideoFormats.java *Checks.java
for suite in EnglishCaptionChecks SpeechCueChecks CaptionTextChecks CaptionTranslatorChecks ModelDirectoryChecks ProviderChecks ShieldChecks; do
    java -cp "$cp" "dev.luma.youtubetv.$suite" "$classes"
done
java -cp "$cp" dev.luma.verba.updates.ReleaseInfoChecks
