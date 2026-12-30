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
javac -encoding UTF-8 -cp "$cp" -d "$classes" fixtures/*.java "$base"/youtubetv/{CaptionCache,CaptionWindow,CaptionText,CaptionBatch,CaptionAudit,CaptionCue,TranslationService,TranslationSettings,ModelDirectory,ModelInfo,ModelWindow,PairingSession,PhoneServer,PhonePage,EnglishCaptions,CaptionTranslator,CaptionRefiner,SpeechCues}.java ../../common/src/main/java/dev/luma/verba/updates/ReleaseInfo.java ../../exoplayer-amzn-2.10.6/library/core/src/main/java/com/google/android/exoplayer2/util/ShieldVideoFormats.java ../../exoplayer-amzn-2.10.6/library/core/src/main/java/com/google/android/exoplayer2/{PlayableBuffer,VodRefill,source/ContiguousQueue}.java ../../exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/{PendingSessionRefresh,parser/parts/SabrPart,parser/parts/PoTokenStatusSabrPart}.java *Checks.java
for suite in EnglishCaptionChecks SpeechCueChecks CaptionTextChecks CaptionWindowChecks CaptionTranslatorChecks ModelDirectoryChecks ModelGuideChecks ModelWindowChecks ProviderChecks ShieldChecks PlayableBufferChecks AdaptiveRefillChecks ContiguousQueueChecks SessionRefreshChecks; do
    java -cp "$cp" "dev.luma.youtubetv.$suite" "$classes"
done
java -cp "$cp" dev.luma.verba.updates.ReleaseInfoChecks
keytool -genkeypair -alias test -keyalg RSA -keysize 2048 -keystore "$classes/test.p12" -storetype PKCS12 -storepass temporary-fixture -dname CN=127.0.0.1 -ext SAN=ip:127.0.0.1 -validity 1 >/dev/null 2>&1
java -cp "$cp" dev.luma.youtubetv.PairingChecks "$classes/test.p12"

# Exercise the same trace gate used to qualify long playback.
python3 -B buffer/test_report.py
