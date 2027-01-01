#!/usr/bin/env bash
# Java 17. Input TSV columns: video ID, relative track file, kind, duration in ms, SHA-256.
set -eu
umask 077
root=$(git rev-parse --show-toplevel)
src=smarttubetv/src/main/java/dev/luma/youtubetv
suite=smarttubetv/verba-tests/captions
input="${1:?input manifest}"
work="${2:?private output directory}"
baseline="${3:-db8667d18297662f71ca3613bf49a7ce7b181933}"
json=$(find "$HOME/.gradle/caches/modules-2/files-2.1/com.vaadin.external.google/android-json" -name 'android-json-0.0.20131108.vaadin1.jar' | head -1)
test "$(shasum -a 256 "$json"|cut -d' ' -f1)" = dfb7bae2f404cfe0b72b4d23944698cb716b7665171812a0a4d0f5926c0fac79
mkdir -p "$work/base-src"
files=(CaptionCue CaptionRhythm CaptionQuantities CaptionReview CaptionText CaptionWindow EnglishCaptions SpeechCues)
base_files=()
for name in "${files[@]}";do
    if [ "$name" = CaptionQuantities ] && ! git -C "$root" cat-file -e "$baseline:$src/$name.java" 2>/dev/null;then
        continue
    fi
    git -C "$root" show "$baseline:$src/$name.java" >"$work/base-src/$name.java"
    base_files+=("$name")
done
for rev in base current;do
    code="$root/$src"
    selected=("${files[@]}")
    if [ "$rev" = base ];then code="$work/base-src"; selected=("${base_files[@]}");fi
    classes="$work/$rev-classes"
    mkdir -p "$classes"
    sources=()
    for name in "${selected[@]}"; do sources+=("$code/$name.java"); done
    javac -encoding UTF-8 -cp "$json" -d "$classes" "${sources[@]}" "$root/$suite/ReplayTracks.java"
    java -Xmx512m -cp "$classes:$json" dev.luma.youtubetv.ReplayTracks "$input" "$work/$rev"
done
