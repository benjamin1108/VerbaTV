#!/bin/bash
# Run against an installed Debug application in an isolated Apple simulator.
# bash apple/Scripts/check-vod.sh <simulator UDID> <ios|tvos>
set -euo pipefail
sim=${1:?simulator UDID}
case "${2:?ios or tvos}" in
  tvos) pkg=dev.luma.verba.appletv ;;
  ios) pkg=dev.luma.verba.mobile ;;
  *) exit 2 ;;
esac
out=$(mktemp -d)
trap 'rm -rf "$out"' EXIT
cd "$out"
mkdir media
cd media
ffmpeg -hide_banner -loglevel error -y -f lavfi -i testsrc2=size=640x360:rate=24 -f lavfi -i anullsrc=channel_layout=stereo:sample_rate=48000 -t 32 -c:v libx264 -preset ultrafast -pix_fmt yuv420p -g 48 -sc_threshold 0 -c:a aac -movflags +faststart movie.mp4
ffmpeg -hide_banner -loglevel error -y -i movie.mp4 -c copy -an -f hls -hls_time 2 -hls_playlist_type vod -hls_segment_type fmp4 -hls_fmp4_init_filename vi.mp4 video.m3u8
ffmpeg -hide_banner -loglevel error -y -i movie.mp4 -c copy -vn -f hls -hls_time 2 -hls_playlist_type vod -hls_segment_type fmp4 -hls_fmp4_init_filename ai.mp4 audio.m3u8
ffmpeg -hide_banner -loglevel error -y -i movie.mp4 -c copy -f hls -hls_time 2 -hls_playlist_type vod mux.m3u8
ffmpeg -hide_banner -loglevel error -y -i movie.mp4 -c copy -an -movflags +faststart vi-only.mp4
ffmpeg -hide_banner -loglevel error -y -i movie.mp4 -c copy -vn -movflags +faststart au-only.mp4
cat >master.m3u8 <<'EOF'
#EXTM3U
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="sounds",NAME="English",LANGUAGE="en",DEFAULT=YES,URI="audio.m3u8"
#EXT-X-MEDIA:TYPE=AUDIO,GROUP-ID="sounds",NAME="中文",LANGUAGE="zh",DEFAULT=NO,URI="audio.m3u8"
#EXT-X-STREAM-INF:BANDWIDTH=3850000,RESOLUTION=640x360,CODECS="avc1.4d401f,mp4a.40.2",AUDIO="sounds"
video.m3u8
EOF
ls -l movie.mp4
cd ..
cache="$(xcrun simctl get_app_container "$sim" "$pkg" data)/Library/Caches"
mkdir -p "$cache/vod"
cp -R media/. "$cache/vod/"
rm -f "$cache/vod-report.json"
SIMCTL_CHILD_VERBA_UI_TEST_MUTE=1 xcrun simctl launch --terminate-running-process --stdout="$PWD/mpv-stdout.log" --stderr="$PWD/mpv-stderr.log" "$sim" "$pkg" --verba-vod-qa
for i in {1..110}; do
  if test -s "$cache/vod-report.json" && jq -e '.done' "$cache/vod-report.json" >/dev/null; then break; fi
  sleep 1
done
cp "$cache/vod-report.json" "report.json"
jq -c '.rows[]' "report.json"
jq -e '.done and (.rows | length == 5) and all(.rows[]; (.engine == "MPV" and .height == 360 and .audio == 48000 and .muted and .at0 and .at18 and .at4 and .peak >= 2 and .peak <= .limit))' "report.json"
