package dev.luma.youtubetv;

import java.util.ArrayList;
import java.util.BitSet;
import java.util.List;

/** 已提交的屏幕只在时间边界交接，暂停和后台写入都不能改屏。 */
final class CaptionWindow {
    static final class Line {
        final int index, last;
        final CaptionCue cue;
        final String text;
        final boolean reviewed, cached, mixed, half;

        Line(int index, int last, CaptionCue cue, String text, boolean reviewed, boolean cached,
             boolean mixed, boolean half) {
            this.index = index;
            this.last = last;
            this.cue = cue;
            this.text = text;
            this.reviewed = reviewed;
            this.cached = cached;
            this.mixed = mixed;
            this.half = half;
        }
        Line combine(Line next) {
            return new Line(index, next.last, new CaptionCue(cue.startMs, next.cue.endMs,
                    cue.text + " " + next.cue.text), CaptionRhythm.join(text, next.text), reviewed,
                    cached && next.cached, mixed || cached != next.cached, next.half);
        }
    }

    private final List<CaptionCue> cues;
    private Line held;
    private long previous = -1, skipUntil = -1;

    CaptionWindow(List<CaptionCue> cues) { this.cues = cues; }
    boolean started() { return previous >= 0; }

    boolean jumped(long position) {
        return previous >= 0 && (position < previous - 150 || position > previous + 1500);
    }

    Line at(long position, int rawIndex, int preceding, String[] drafts, BitSet cached, String[] proofs,
            BitSet proofCache, float speed, CaptionRhythm.Layout layout) {
        CaptionCue raw = rawIndex < 0 ? null : cues.get(rawIndex);
        boolean discontinuity = jumped(position);
        boolean landing = !started() || discontinuity;
        if (!discontinuity && position <= previous) return held;
        previous = position;
        if (discontinuity) { held = null; skipUntil = -1; }
        if (position < skipUntil) return null;
        if (held != null && position < held.cue.endMs && (rawIndex <= held.last || raw == null)) return held;
        if (!discontinuity && held != null && position >= held.cue.endMs
                && (raw == null || raw.startMs < held.cue.startMs)) {
            // 只跨过已知的短空隙或重叠旧句的短尾。新句按时切入，片尾立即清屏。
            long until = preceding + 1 < cues.size() ? cues.get(preceding + 1).startMs : Long.MAX_VALUE;
            if (raw != null) until = Math.min(until, raw.endMs);
            if (until - held.cue.endMs <= CaptionRhythm.BRIDGE_MS && preceding + 1 < cues.size()
                    && !cues.get(preceding+1).breakBefore
                    && !SpeechCues.startsTurn(cues.get(preceding+1).text)) return held;
        }
        if (raw == null) return held = null;
        if (landing && position > raw.startMs + 350 && (raw.endMs - position) / speed < 650) {
            skipUntil = raw.endMs;
            return held = null;
        }
        boolean reviewed = proofs[rawIndex] != null;
        String[] values = reviewed ? proofs : drafts;
        BitSet local = reviewed ? proofCache : cached;
        List<Line> parts = new ArrayList<>();
        for (int i = rawIndex; i < cues.size() && i < rawIndex+12; i++) {
            CaptionCue cue = cues.get(i);
            String text = values[i];
            if (i != rawIndex && (cue.breakBefore || cue.startMs - position >= 12000
                    || reviewed != (proofs[i] != null) || text == null)) break;
            if (text == null) return held = new Line(i, i, cue, "", false, false, false, false);
            int cut = reviewed ? text.indexOf('|') : -1;
            if (cut > 0 && cue.left != null) {
                boolean consumed = i == rawIndex && held != null && held.last == i && held.half;
                if (!consumed && position < cue.right.startMs) {
                    parts.add(new Line(i, i, cue.left, text.substring(0,cut).trim(), true, local.get(i), false, true));
                }
                parts.add(new Line(i, i, cue.right, text.substring(cut+1).trim(), true, local.get(i), false, false));
            } else {
                parts.add(new Line(i, i, cue, text, reviewed, local.get(i), false, false));
            }
        }
        return held = CaptionRhythm.plan(parts, position, speed, layout);
    }
}
