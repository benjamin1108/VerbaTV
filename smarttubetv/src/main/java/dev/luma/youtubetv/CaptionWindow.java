package dev.luma.youtubetv;

import java.util.List;

/** 同一时间轴只允许一次较早的补显，已经读到的译文保持不变。 */
final class CaptionWindow {
    private static final long MAX_BRIDGE_MS = 160;
    static final class Line {
        final int index;
        final CaptionCue cue;
        final String text;
        Line(int index, CaptionCue cue, String text) {
            this.index = index;
            this.cue = cue;
            this.text = text;
        }
    }

    private final List<CaptionCue> cues;
    private Line held;
    private long previous = -1;

    CaptionWindow(List<CaptionCue> cues) { this.cues = cues; }
    boolean started() { return previous >= 0; }

    Line at(long position, int rawIndex, int preceding, String translation) {
        CaptionCue raw = rawIndex < 0 ? null : cues.get(rawIndex);
        boolean discontinuity = previous >= 0 && (position < previous - 150 || position > previous + 1500);
        if (!discontinuity && position < previous) return held;
        previous = position;
        if (!discontinuity && held != null && position >= held.cue.endMs
                && (raw == null || raw.startMs < held.cue.startMs)) {
            // 只跨过已知的短空隙或重叠旧句的短尾。新句按时切入，片尾立即清屏。
            long until = preceding + 1 < cues.size() ? cues.get(preceding + 1).startMs : Long.MAX_VALUE;
            if (raw != null) until = Math.min(until, raw.endMs);
            if (until - held.cue.endMs <= MAX_BRIDGE_MS) return held;
        }
        if (held != null && held.cue == raw) {
            if (held.text.isEmpty() && !translation.isEmpty()
                    && raw.endMs - position >= Math.max(1200, Math.min(2600, translation.length() * 65L))) {
                held = new Line(rawIndex, raw, translation);
            }
        } else {
            held = raw == null ? null : new Line(rawIndex, raw, translation);
        }
        return held;
    }
}
