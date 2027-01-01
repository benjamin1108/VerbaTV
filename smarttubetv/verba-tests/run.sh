#!/bin/bash
set -eu
cd "$(dirname "$0")"
classes=$(mktemp -d)
trap 'rm -rf "$classes"' EXIT
test_jar() {
    local group=$1 artifact=$2 version=$3 expected=$4 jar path
    jar=$(find "$HOME/.gradle/caches/modules-2/files-2.1/$group/$artifact/$version" -name "$artifact-$version.jar" 2>/dev/null | head -1)
    if [ -z "$jar" ]; then
        jar="$classes/$artifact-$version.jar"
        path=$(printf '%s' "$group" | tr '.' '/')
        curl -fLsS --retry 2 "https://repo.maven.apache.org/maven2/$path/$artifact/$version/$artifact-$version.jar" -o "$jar" || return 1
    fi
    if [ "$(shasum -a 256 "$jar" | cut -c1-64)" != "$expected" ]; then
        echo "Unexpected checksum for $artifact-$version.jar" >&2
        return 1
    fi
    printf '%s' "$jar"
}
json=$(test_jar com.vaadin.external.google android-json 0.0.20131108.vaadin1 dfb7bae2f404cfe0b72b4d23944698cb716b7665171812a0a4d0f5926c0fac79)
http=$(test_jar com.squareup.okhttp3 okhttp 3.12.13 508234e024ef7e270ab1a6d5b356f5b98e786511239ca986d684fd1e2cf7bc82)
io=$(test_jar com.squareup.okio okio 1.15.0 693fa319a7e8843300602b204023b7674f106ebcb577f2dd5807212b66118bd2)
gson=$(test_jar com.google.code.gson gson 2.8.2 b7134929f7cc7c04021ec1cc27ef63ab907e410cf0588e397b8851181eb91092)
cp="$classes:$json:$gson:$http:$io:$ANDROID_HOME/platforms/android-34/android.jar"
base=../src/main/java/dev/luma
javac -encoding UTF-8 -cp "$cp" -d "$classes" fixtures/*.java "$base"/youtubetv/{DraftRepair,DraftSequence,CaptionLinks,CaptionChoices,CaptionRepairs,CaptionScope,CaptionPatch,CaptionPatchStore,CaptionQuantities,CaptionCache,CaptionWindow,CaptionRhythm,CaptionPrompts,CaptionReview,CaptionReviewQueue,CaptionText,CaptionAudit,CaptionCue,TranslationService,TranslationSettings,ModelDirectory,ModelInfo,ModelWindow,PairingSession,PhoneServer,PhonePage,EnglishCaptions,CaptionTranslator,SpeechCues}.java ../../common/src/main/java/dev/luma/verba/updates/{ReleaseInfo,GitHubHttp,Cancel,UpdateError,UpdateDisplay,UpdateChecks,UpdateTrace,Download,DownloadStore}.java update/*Checks.java ../../exoplayer-amzn-2.10.6/library/core/src/main/java/com/google/android/exoplayer2/util/ShieldVideoFormats.java ../../exoplayer-amzn-2.10.6/library/core/src/main/java/com/google/android/exoplayer2/{PlayableBuffer,VodRefill,source/ContiguousQueue}.java ../../exoplayer-amzn-2.10.6/library/sabr/src/main/java/com/google/android/exoplayer2/source/sabr/{PendingSessionRefresh,parser/parts/SabrPart,parser/parts/PoTokenStatusSabrPart}.java *Checks.java
for suite in EnglishCaptionChecks CaptionRuntimeChecks CaptionQuantityChecks AsrReplayChecks AsrVttChecks WebVttBlockChecks AsrOverlapChecks TrackOriginChecks DraftTailChecks DraftSequenceChecks DraftIdentityChecks DraftUpgradeChecks CaptionDateChecks ReviewScopeChecks ScopedTransactionChecks CaptionChoiceChecks CaptionLinkChecks CaptionPatchChecks CaptionPatchFlowChecks CaptionReviewQueueChecks SpeechCueChecks CaptionTextChecks CaptionWindowChecks CaptionRhythmChecks CaptionGroupChecks CaptionTranslatorChecks ModelDirectoryChecks ModelGuideChecks ModelWindowChecks ProviderChecks ShieldChecks PlayableBufferChecks AdaptiveRefillChecks ContiguousQueueChecks SessionRefreshChecks; do
    java -cp "$cp" "dev.luma.youtubetv.$suite" "$classes"
done
java -cp "$cp" dev.luma.verba.updates.ReleaseInfoChecks
for suite in ManifestChecks ArchiveChecks TraceChecks CheckDeadlineChecks DisplayChecks DownloadChecks ResumeChecks ProfileChecks; do
    java -Djava.io.tmpdir="$classes" -cp "$cp" "dev.luma.verba.updates.$suite"
done
python3 -B update/workflow_checks.py
keytool -genkeypair -alias test -keyalg RSA -keysize 2048 -keystore "$classes/test.p12" -storetype PKCS12 -storepass temporary-fixture -dname CN=127.0.0.1 -ext SAN=ip:127.0.0.1 -validity 1 >/dev/null 2>&1
java -cp "$cp" dev.luma.youtubetv.PairingChecks "$classes/test.p12"

# Exercise the same trace gate used to qualify long playback.
python3 -B buffer/test_report.py
python3 -B captions/test_trace.py
