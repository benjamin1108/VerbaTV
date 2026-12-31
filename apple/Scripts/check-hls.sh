#!/bin/bash
# Offline media delivery and decode. Requires ffmpeg and Python 3.
set -euo pipefail
cd "$(dirname "$0")/../.."
scratch=$(mktemp -d)
trap 'rm -r "$scratch"' EXIT
sourceDir=${1:-"$scratch/fixture"}
if [[ $# -eq 0 ]]; then python3 apple/Benchmarks/fixture.py "$sourceDir"; fi
xcrun swiftc -j 4 -swift-version 5 apple/Core/*/*.swift apple/UI/Browse/SearchFilters.swift \
  apple/TV/Player/TVRelated.swift apple/UI/Studio/CaptionSurface.swift \
  apple/UI/Studio/ModelInfo.swift apple/TV/PhoneSetup/{PairingSession,LocalIdentity}.swift \
  apple/Benchmarks/HLSReplay.swift -o "$scratch/replay"
xcrun swiftc -parse-as-library -swift-version 5 apple/Benchmarks/DecodeReplay.swift -o "$scratch/decode"
for mode in --normal --wave; do
  "$scratch/replay" "$sourceDir" "$scratch" "$mode"
  "$scratch/decode" "$scratch"
  ffmpeg -nostdin -hide_banner -v error -xerror -i "$scratch/0.mp4" -i "$scratch/1.mp4" \
    -map 0:v:0 -map 1:a:0 -f null -
  for track in 0 1; do
    ffprobe -v error -show_entries stream=codec_name,duration -of csv "$scratch/$track.mp4"
  done
done
