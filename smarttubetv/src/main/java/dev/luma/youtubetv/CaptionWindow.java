package dev.luma.youtubetv;

import java.util.List;
import java.util.concurrent.atomic.AtomicReferenceArray;

/** Decide what to read at a media boundary. Translation and disk workers never mutate a displayed line. */
final class CaptionWindow {
    static final long START_MS = 30000, LOW_MS = 8000, MIN_READ_MS = 1200;
    static final class Line {
        final CaptionCue cue;
        final String text;
        final boolean review;
        Line(CaptionCue cue, String text, boolean review) {
            this.cue = cue;
            this.text = text == null ? "" : text;
            this.review = review;
        }
    }
    private final List<CaptionCue> cues;
    private Line held;
    private long previous = -1, coveredUntil = -1, buffered;
    private boolean reviewing, merged;

    CaptionWindow(List<CaptionCue> cues) { this.cues = cues; }
    boolean started() { return previous >= 0; }
    boolean reviewing() { return reviewing; }
    long buffered() { return buffered; }

    Line at(long position, int rawIndex, int preceding, String preview, AtomicReferenceArray<String> proof,
            AtomicReferenceArray<CaptionCue> groups, boolean complete) {
        CaptionCue raw = rawIndex < 0 ? null : cues.get(rawIndex);
        boolean discontinuity = previous >= 0 && (position < previous - 150 || position > previous + 1500);
        previous = position;
        if (held != null && position >= held.cue.startMs && position < held.cue.endMs && (merged || held.cue == raw)) {
            // One early fill of an empty translation slot. Never flash a late answer or change wording.
            if (!held.review && held.text.isEmpty() && preview != null && !preview.isEmpty()
                    && held.cue.endMs - position >= Math.max(MIN_READ_MS, Math.min(2600, preview.length() * 65L))) held = new Line(raw, preview, false);
            return held;
        }
        if (discontinuity) { reviewing = false; coveredUntil = -1; }
        held = null;
        int index = rawIndex >= 0 ? rawIndex : preceding;
        if (index < 0) return null;
        CaptionCue group = groups == null ? null : groups.get(index);
        if (group != null && (position < group.startMs || position >= group.endMs)) group = null;
        if (raw == null && group == null) return null;
        // A new merge which starts inside a previously read preview would replay the beginning.
        boolean repeats = group != null && group.startMs < coveredUntil;
        if (repeats && raw == null) return null;
        buffered = lead(position, index, proof);
        boolean available = proof != null && proof.get(index) != null;
        reviewing = available && !repeats && (complete || buffered >= (reviewing ? LOW_MS : START_MS));
        if (raw == null && !reviewing) return null;
        merged = reviewing && group != null;
        CaptionCue chosen = merged ? group : raw;
        coveredUntil = chosen.endMs;
        held = new Line(chosen, reviewing ? proof.get(index) : preview, reviewing);
        return held;
    }

    // Count consecutive translated speech, never gaps of silence or results beyond a missing cue.
    private long lead(long now, int first, AtomicReferenceArray<String> lines) {
        if (lines == null) return 0;
        long total = 0;
        long end = now;
        for (int i = first; i < cues.size() && total < START_MS; i++) {
            if (lines.get(i) == null || lines.get(i).isEmpty()) break;
            CaptionCue cue = cues.get(i);
            total += Math.max(0, cue.endMs - Math.max(end, cue.startMs));
            end = Math.max(end, cue.endMs);
        }
        return total;
    }
}
