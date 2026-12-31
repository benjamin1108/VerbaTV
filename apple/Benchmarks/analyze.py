"""Summarize only typed, anonymous buffer lab records. No URL or raw error output."""
import argparse
import collections
import csv
import json
import math
from pathlib import Path


def distribution(values):
    xs = sorted(x for x in values if math.isfinite(x))
    if not xs:
        return None
    return {name: round(xs[round(q * (len(xs) - 1))], 4) for name, q in (
        ("min", 0), ("p05", .05), ("median", .5), ("p95", .95), ("max", 1))}


def events(path):
    with path.open(errors='replace') as log:
        for line in log:
            fields = line.split()
            if len(fields) < 2:
                continue
            try:
                timestamp = float(fields[0])
            except ValueError:
                continue
            if math.isfinite(timestamp):
                yield timestamp, fields[1], fields[2:]


def batches(records):
    rows = []
    pending = collections.defaultdict(collections.deque)
    last_start = None
    last_row = {}
    timing = None
    for t, kind, data in records:
        if kind == "begin":
            target = int(data[0])
            row = dict(start_s=t, gap_s=None if last_start is None else round(t - last_start, 3),
                       target_ms=target, estimate_bps=int(data[1]), elapsed_s=None, ttfb_s=None,
                       bytes=None, mbps=None, status=None, error=None, refused=False,
                       retained_bytes=None, track_durations_s=None)
            rows.append(row)
            pending[target].append(row)
            last_start = t
        elif kind == "timing":
            timing = float(data[1])
        elif kind in ("end", "requestError"):
            target = int(data[0])
            if not pending[target]:
                continue
            row = pending[target].popleft()
            last_row[target] = row
            if kind == "end":
                seconds, latency, size = float(data[1]), float(data[2]), int(data[3])
                row.update(elapsed_s=round(seconds, 5), ttfb_s=latency if latency >= 0 else timing,
                           bytes=size, status=int(data[4]), mbps=round(size * 8e-6 / seconds, 4))
            else:
                row.update(elapsed_s=round(t - row["start_s"], 4), error=int(data[1]))
            timing = None
        elif kind in ("batch", "refused") and int(data[0]) in last_row:
            row = last_row[int(data[0])]
            if kind == "refused":
                row["refused"] = True
                continue
            durations = collections.defaultdict(float)
            seen = set()
            for part in data[2].split(",") if len(data) > 2 else []:
                tag, index, start, duration, size = part.split(":")
                if (tag, index) not in seen:
                    durations[int(tag)] += float(duration)
                    seen.add((tag, index))
            row.update(retained_bytes=int(data[1]),
                       track_durations_s=json.dumps({k: round(v, 5) for k, v in durations.items()}))
    return rows


def seek_data(records, has_frames):
    seeks = []
    current = None
    for t, kind, args in records:
        if kind == "seek":
            current = dict(at_s=t, origin=float(args[0]), target=float(args[1]),
                           landed_s=None, advanced_2s=None)
            seeks.append(current)
        if current is None or kind != ("decoded" if has_frames else "sample"):
            continue
        delta = float(args[0]) - current["target"]
        delay = t - current["at_s"]
        if current["landed_s"] is None and -.25 <= delta <= 1:
            current["landed_s"] = round(delay, 3)
        if current["landed_s"] is not None and 2 <= delta <= delay + .5:
            current["advanced_2s"] = round(delay, 3)
            current = None
    return seeks


def summary(path, output=None):
    records = list(events(path))
    by_kind = collections.defaultdict(list)
    for t, kind, data in records:
        by_kind[kind].append((t, data))
    rows = batches(records)
    if output and rows:
        with output.open("w", newline="") as dst:
            writer = csv.DictWriter(dst, fieldnames=rows[0].keys())
            writer.writeheader()
            writer.writerows(rows)
    mode = by_kind["start"][0][1][0] if by_kind["start"] else None
    first = by_kind["advancing"][0][0] if by_kind["advancing"] else None
    terminal = by_kind["complete"] or by_kind["fatal"]
    last = terminal[0][0] if terminal else records[-1][0] if records else 0
    frames = by_kind["decoded"]
    seeks = seek_data(records, bool(frames))
    samples = [(t, float(a[0]), float(a[1]), int(a[2])) for t, a in by_kind["sample"]
               if first is not None and t >= first]
    seek_intervals = [(s["at_s"], s["at_s"] + (s["landed_s"] or 0)) for s in seeks]
    waits, active_buffer = [], []
    waiting = None
    frozen = None
    prev = None
    for t, clock, loaded, status in samples:
        seeking = any(a < t < b for a, b in seek_intervals)
        if not seeking:
            active_buffer.append(loaded)
        if prev is not None and abs(clock - prev[1]) < .001 and not seeking:
            frozen = frozen if frozen is not None else prev[0]
        else:
            frozen = None
        if not seeking and (status != 2 or loaded <= .02 or frozen is not None):
            if waiting is None:
                waiting = t if frozen is None else frozen
        elif waiting is not None:
            waits.append((waiting, round(t - waiting, 3)))
            waiting = None
        prev = t, clock
    if waiting is not None:
        waits.append((waiting, round(last - waiting, 3)))
    stalls = [(t, duration) for t, duration in waits if duration >= .75]
    # Dynamic windows carry the exact playhead used by the store. Earlier
    # comparison runs only had a recent sample and the two track endpoints.
    reserve, recovery = [], []
    low, position = None, None
    has_windows = bool(by_kind["window"])
    for t, kind, args in records:
        if first is None or t < first or t > last:
            continue
        if kind in ("seek", "item"):
            position = None
        elif kind == "sample":
            position = (t, float(args[0]))
        if has_windows and kind == "window":
            value = float(args[1])
        elif not has_windows and kind == "reserve" and position and t - position[0] <= .4 and args[5] == "true":
            value = max(0, min(float(args[0]), float(args[1])) - position[1])
        else:
            continue
        reserve.append(value)
        if value < 10 and low is None:
            low = t
        elif value >= 10 and low is not None:
            recovery.append(round(t - low, 3))
            low = None
    duration = round(last - first, 3) if first is not None else 0
    cache = max((r["retained_bytes"] or 0 for r in rows), default=0)
    refusals = [int(d[0]) for _, d in by_kind["refused"]]
    protection = [int(d[0]) for _, d in by_kind["protection"]]
    gaps = [b[0] - a[0] for a, b in zip(samples, samples[1:])]
    frame_gaps = [b[0] - a[0] for a, b in zip(frames, frames[1:])]
    reasons = []
    if by_kind["fatal"] or not by_kind["complete"] or duration < 1800:
        reasons.append("incomplete")
    if refusals:
        reasons.append("refused")
    if stalls:
        reasons.append("stalled")
    if len(seeks) != 4 or any(not s["advanced_2s"] for s in seeks):
        reasons.append("seeks")
    if cache > 40 * 1024 * 1024 or low is not None:
        reasons.append("reserve")
    if not frames:
        reasons.append("no_frame_probe")
    elif samples and samples[-1][0] - frames[-1][0] >= .75:
        reasons.append("lost_video")
    if any(x >= 1 for x in gaps):
        reasons.append("missing_samples")
    if mode in ("abr", "shared") and (not by_kind["switch"] or not frames or int(frames[-1][1][1]) != 144):
        reasons.append("quality")
    if mode == "retry" and not any(r["error"] == 503 for r in rows):
        reasons.append("no_503")
    if mode in ("wave", "roaming") and not any((r["ttfb_s"] or 0) > 20 for r in rows):
        reasons.append("no_wave")
    if mode == "roaming" and len({round(r["ttfb_s"], 2) for r in rows if r["ttfb_s"]}) < 4:
        reasons.append("no_variability")
    if mode in ("normal", "wave", "roaming", "retry") and by_kind["switch"]:
        reasons.append("unexpected_switch")
    if any(float(d[1]) < float(d[0]) or float(d[1]) - float(d[0]) > .05 for _, d in by_kind["aligned"]):
        reasons.append("misaligned_switch")
    if mode in ("normal", "wave", "roaming", "retry", "shared", "abr") and not reserve:
        reasons.append("no_reserve_probe")
    if any(a[1] - b[1] > .25 and not any(a[0] <= s["at_s"] < b[0] for s in seeks)
           for a, b in zip(samples, samples[1:])):
        reasons.append("clock_regression")
    # Treat a long gap in decoded samples as inconclusive if there is no
    # corresponding clock advance. Preserve both maxima in the report.
    if any((b[0] - a[0]) - (float(b[1][0]) - float(a[1][0])) >= .75
           and not any(a[0] <= s["at_s"] < b[0] for s in seeks)
           for a, b in zip(frames, frames[1:])):
        reasons.append("decode_gap")
    return dict(mode=mode, passed=not reasons, failures=reasons, observed_s=duration,
                startup_s=first, first_decoded_s=frames[0][0] if frames else None,
                last_decoded_clock=float(frames[-1][1][0]) if frames else None,
                last_clock=samples[-1][1] if samples else None,
                sample_count=len(samples), max_sample_gap_s=round(max(gaps, default=0), 3),
                max_frame_gap_s=round(max(frame_gaps, default=0), 3),
                stalls=stalls, stall_s=round(sum(d for t, d in stalls), 3),
                short_waits=[(t, d) for t, d in waits if d < .75],
                buffer_s=distribution(active_buffer), proxy_s=distribution(reserve),
                high_water_s=distribution([float(d[3]) for _, d in by_kind["window"]]),
                resume_s=distribution([float(d[2]) for _, d in by_kind["window"]]),
                tail_s=distribution([float(d[4]) for _, d in by_kind["window"]]),
                low_recovery_s=recovery, peak_bytes=cache, seeks=seeks,
                alignment_s=[round(float(d[1])-float(d[0]), 5) for _, d in by_kind["aligned"]],
                first_28s_request=next((r["start_s"] for r in rows if r["target_ms"] >= 28000), None),
                batches=len(rows), payload_bytes=sum(r["bytes"] or 0 for r in rows),
                mbps=distribution([r["mbps"] for r in rows if r["mbps"] and not r["refused"]]),
                ttfb_s=distribution([r["ttfb_s"] for r in rows if r["ttfb_s"] is not None]),
                delivery_s=distribution([float(d[1]) for _, d in by_kind["serve"]]),
                errors=dict(collections.Counter(r["error"] for r in rows if r["error"])),
                refusal_ms=refusals, protection=protection, switches=by_kind["switch"],
                tracks=[v for _, v in by_kind["tracks"]])


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("log", type=Path)
    parser.add_argument("--csv", type=Path)
    args = parser.parse_args()
    result = summary(args.log, args.csv)
    print(json.dumps(result, indent=2))
    raise SystemExit(0 if result["passed"] else 1)
