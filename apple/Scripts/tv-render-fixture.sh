#!/bin/bash
# Generate a silent, local VP9 Profile 2 PQ test pattern for the tvOS QA build.
# No app installation or device communication. Media never enters the repository.
set -euo pipefail
out=${1:?Usage: tv-render-fixture.sh /path/to/output.mp4 [long|seek]}
mode=${2:-long}
[[ ! -e "$out" ]] || { echo "Output already exists." >&2; exit 1; }
tmp=$(mktemp -d)
trap 'rm -r "$tmp"' EXIT

case "$mode" in
  long) size=1280x720; period=6; loops=329; duration=1980
        filter=scale=3840:2160:flags=bilinear; rate=(-b:v 1300k) ;;
  seek) size=3840x2160; period=8; loops=39; duration=320
        filter=noise=alls=6:allf=t+u; rate=(-b:v 24M -maxrate 24M -minrate 24M -bufsize 48M) ;;
  *) echo "Unknown test mode." >&2; exit 1 ;;
esac
pq=(-colorspace bt2020nc -color_trc smpte2084 -color_primaries bt2020 -color_range tv)
ffmpeg -nostdin -v error -f lavfi -i "testsrc2=size=$size:rate=30:duration=$period" \
  -vf "$filter,format=yuv420p10le" -c:v libvpx-vp9 -profile:v 2 "${pq[@]}" \
  -threads 6 -speed 7 -deadline realtime -row-mt 1 -tile-columns 2 -lag-in-frames 0 -g 60 \
  "${rate[@]}" "$tmp/source.webm"
mux=(-stream_loop "$loops" -i "$tmp/source.webm" -f lavfi -i anullsrc=channel_layout=stereo:sample_rate=48000
     -t "$duration" -c:v copy -c:a aac -b:a 64k)
if [[ $mode == long ]]; then
  ffmpeg -nostdin -v error "${mux[@]}" "$tmp/clock.mkv"
  mux=(-i "$tmp/clock.mkv" -map 0 -c copy)
fi
ffmpeg -nostdin -v error -n "${mux[@]}" "${pq[@]}" -movflags +write_colr+faststart "$out"
ffprobe -v error -show_entries stream=codec_name,width,height,avg_frame_rate,bit_rate,color_transfer,pix_fmt:format=duration \
  -of compact "$out"
