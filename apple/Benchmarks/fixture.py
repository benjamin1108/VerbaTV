"""Build silent 36-minute fMP4 test media with independent audio and video sidx."""
import argparse
import pathlib
import struct
import subprocess
import xml.etree.ElementTree as ET


def fixture(root, low):
    root.mkdir(parents=True, exist_ok=True)
    size, bitrate = ("256x144", "115k") if low else ("480x270", "440k")
    mpd = root / "media.mpd"
    if not mpd.exists():
        subprocess.run([
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-f", "lavfi", "-i",
            f"testsrc2=size={size}:rate=12", "-f", "lavfi", "-i", "anullsrc=channel_layout=stereo:sample_rate=48000",
            "-t", "2160", "-map", "0:v", "-map", "1:a", "-c:v", "libx264", "-preset", "ultrafast",
            "-threads", "2", "-b:v", bitrate, "-g", "48", "-keyint_min", "48", "-sc_threshold", "0",
            "-pix_fmt", "yuv420p", "-c:a", "aac", "-b:a", "96k", "-f", "dash", "-seg_duration", "4",
            "-use_timeline", "1", "-use_template", "1", "-adaptation_sets", "id=0,streams=v id=1,streams=a",
            str(mpd)
        ], check=True)
    templates = ET.parse(mpd).findall(".//{*}SegmentTemplate")
    if len(templates) != 2:
        raise ValueError("Expected one video and one audio track")
    for track, template in enumerate(templates):
        scale = int(template.attrib["timescale"])
        times = [int(s.attrib["d"]) for s in template.findall(".//{*}S")
                 for _ in range(int(s.attrib.get("r", 0)) + 1)]
        init = (root / f"init-stream{track}.m4s").read_bytes()
        idx = struct.pack(">I4sIIIIIHH", 32 + len(times) * 12, b"sidx", 0, 1, scale, 0, 0, 0, len(times))
        idx += b"".join(struct.pack(">III", (root / f"chunk-stream{track}-{i:05d}.m4s").stat().st_size,
                                    ticks, 0) for i, ticks in enumerate(times, 1))
        (root / f"init-{track}").write_bytes(init + idx)
        print(track, len(times), sum(times) / scale)


if __name__ == "__main__":
    args = argparse.ArgumentParser()
    args.add_argument("root", type=pathlib.Path)
    args.add_argument("--low", action="store_true")
    spec = args.parse_args()
    fixture(spec.root, spec.low)
