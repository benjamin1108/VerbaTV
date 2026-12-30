"""Summarize one continuous VerbaFlow capture, without echoing other log lines."""
import argparse
from collections import Counter, deque
import re


def records(filename):
    with open(filename, errors="replace") as lines:
        for line in lines:
            if "VerbaFlow:" not in line:
                continue
            fields = re.findall(r"(\w+)=([^\s]+)", line.split("VerbaFlow:", 1)[1])
            record = {k: int(v) if v.lstrip("-").isdigit() else v for k, v in fields}
            if "ms" in record:
                yield record


def distribution(data):
    if not data:
        return "n/a"
    values = sorted(data)
    return "/".join(str(round(values[round((len(values) - 1) * p)], 2))
                    for p in (0, .05, .50, .95, 1))


def refill_summary(log):
    """Descriptive only. Measure observed holds, not changes to the frozen gate."""
    ready = loading = dispatch = low_start = lowest = None
    cursors, gaps, waits, recoveries, minima = [], [], [], [], []
    for e in log:
        now = e["ms"]
        if ("seek" in e or "state" in e or e.get("play") == "false"):
            ready = loading = dispatch = low_start = lowest = None
        if e.get("state") == 3 or (e.get("clock") == 3 and e.get("play") == "true"):
            if ready is None:
                ready = now
        # Keep startup/seek figures in the main report. A low at a seek or pause
        # cannot count as an automatic recovery on resuming playback.
        if ready is None or now - ready < 5000:
            continue
        if "refill" in e:
            current = e["refill"] == "true"
            if loading is False and current:
                cursors.append(e["cursor"])
                gaps.append(e["high"] - e["cursor"])
                dispatch = now
            if not current:
                dispatch = None
            loading = current
        if "begin" in e and dispatch is not None:
            waits.append(now - dispatch)
            dispatch = None
        if e.get("clock") != 3 or e.get("play") != "true":
            continue
        if low_start is None and e["buf"] < 8000:
            low_start, lowest = now, e["buf"]
        if low_start is not None:
            lowest = min(lowest, e["buf"])
            if e["buf"] >= 14000:
                recoveries.append(now - low_start)
                minima.append(lowest)
                low_start = lowest = None
    return cursors, gaps, waits, recoveries, minima


def report(filename, gate):
    log = list(records(filename))
    if not log:
        raise ValueError("No VerbaFlow records")
    origin = log[0]["ms"]
    ready = seek = stall = previous = None
    previous_position = None
    seeks, stalls, jumps, samples = [], [], [], []
    queues, requests = {}, {}
    recent = deque()
    stopped = False
    reloads = []
    chunks = {1: [], 2: []}
    errors, formats, controls, states = Counter(), Counter(), Counter(), Counter()
    run = longest = peak = holds = below = 0
    for e in log:
        now = e["ms"]
        if "refill" in e:
            controls[e["low"], e["high"], e["limit"]] += 1
            peak = max(peak, e["bytes"])
            holds += int(e["byteLimit"] == "true" and e["refill"] == "false")
        if "queue" in e:
            queues[e["queue"]] = e
        if "begin" in e:
            requests[e["req"]] = e
        if "done" in e:
            start = requests.pop(e["req"], None)
            track = e["done"]
            if track in chunks and start and e["end"] > 0:
                formats[track, e["codec"], e["height"], e["rate"], e["reason"]] += 1
                # No previous tail on the first chunk after a reset. Its nominal start can
                # be zero even for a seek to the middle. Exclude it from gain and drift.
                gain = e["tail"] - start["tail"] if start["tail"] >= 0 and e["tail"] >= 0 else None
                drift = e["tail"] - e["end"] if gain is not None else None
                rate = e["bytes"] * .008 / e["elapsed"] if e["elapsed"] > 0 else None
                chunks[track].append((e["elapsed"], e["ttfb"], e["bytes"], rate, gain, drift))
        if "error" in e:
            errors[e["kind"], e["http"], e["retry"]] += 1
        if "seek" in e:
            recent.clear()
            stopped = False
            seek = now
            queues.clear()
            previous = previous_position = None
            run = 0
        if "state" in e:
            states[e["state"]] += 1
            if e["state"] == 1 and ready is not None and seek is None:
                reloads.append(now - origin)
                if stall is None:
                    stall = now
            if e["state"] == 2 and ready is not None and seek is None and stall is None:
                stall = now
            if e["state"] == 3:
                if ready is None:
                    ready = now
                if stall is not None:
                    stalls.append((stall - origin, now - stall))
                    stall = None
                if seek is not None:
                    seeks.append(now - seek)
                    seek = None
            else:
                previous = previous_position = None
                run = 0
        if "state" in e and e["state"] != 3:
            recent.clear()
            stopped = False
        if "clock" not in e:
            continue
        if e["clock"] != 3 or e.get("play") != "true":
            recent.clear()
            stopped = False
            previous = previous_position = None
            run = 0
            continue
        # Keep the oldest sample still within 100 ms of progress. Eight consecutive
        # one-second ticks at the same PTS are a stop even if the logger never skipped.
        while recent and e["pos"] - recent[0][1] >= 100:
            recent.popleft()
        stalled = bool(recent and now - recent[0][0] >= 2000)
        if previous is not None:
            wall, delta = now - previous, e["pos"] - previous_position
            if delta < 0 or delta > wall * 1.1 + 750:
                jumps.append((now - origin, wall, delta))
                recent.clear()
                stalled = False
                run = 0
            elif stalled:
                if not stopped:
                    jumps.append((now - origin, now - recent[0][0], e["pos"] - recent[0][1]))
                run = 0
            else:
                run += delta
                longest = max(run, longest)
        recent.append((now, e["pos"]))
        stopped = stalled
        previous, previous_position = now, e["pos"]
        if any(k not in queues or now - queues[k]["ms"] > 1250 for k in (1, 2)):
            continue
        a, v = [max(0, queues[k]["pts"] - e["pos"]) for k in (1, 2)]
        samples.append((e["buf"], a, v, min(a, v)))
        below += int(min(a, v) < 3000)
    print("wall_ms", log[-1]["ms"] - origin, "longest_play_ms", longest,
          "ready_ms", ready - origin if ready else None, "seek_ms", seeks)
    print("states", dict(states), "stalls_ms", stalls, "pending", stall, seek,
          "clock_jumps", jumps[:10], "jump_count", len(jumps), "reloads", reloads, "errors", dict(errors))
    print("min/p05/p50/p95/max", "samples", len(samples), "below_3s", below)
    for i, label in enumerate(("reported", "audio", "video", "minimum")):
        print(label, distribution([sample[i] for sample in samples]))
    print("controls", dict(controls), "peak_bytes", peak, "byte_holds", holds)
    print("track/codec/height/bps/reason", dict(formats))
    for track, rows in chunks.items():
        print("track", track, "responses", len(rows))
        for i, label in enumerate(("elapsed_ms", "ttfb_ms", "bytes", "Mbps", "gain_ms", "drift_ms")):
            print(label, distribution([r[i] for r in rows if r[i] is not None]))
    cursors, gaps, waits, recoveries, minima = refill_summary(log)
    print("reopens", len(cursors), "cursor_ms", distribution(cursors),
          "below_high_ms", distribution(gaps), "dispatches", len(waits), "wait_ms", distribution(waits))
    print("recoveries_8_to_14", len(recoveries), "recovery_ms", distribution(recoveries),
          "lowest_reported_ms", distribution(minima))
    if gate:
        if (longest < 1800000 or len(samples) < 1500 or not all(chunks.values())
                or len(seeks) < 2 or stalls or stall is not None or seek is not None
                or jumps or reloads or ready is None):
            raise SystemExit("Incomplete or failed playback gate. Inspect trace and crash logs.")
        print("Long playback and seek trace passed. Check first frame, crash logs and recovery separately.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("capture")
    parser.add_argument("--gate", action="store_true")
    args = parser.parse_args()
    report(args.capture, args.gate)
