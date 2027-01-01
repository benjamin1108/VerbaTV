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

    Line at(long position, int rawIndex, int preceding, String[] drafts, BitSet cached, CaptionReview.Group[] proofs,
            BitSet proofCache, float speed, CaptionRhythm.Layout layout) {
        CaptionCue raw = rawIndex < 0 ? null : cues.get(rawIndex);
        boolean discontinuity = jumped(position);
        boolean landing = !started() || discontinuity;
        if (!discontinuity && position <= previous) return held;
        long before = previous;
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
        // A seek may land between two members, even though the reviewed screen covers the gap.
        int member = rawIndex >= 0 ? rawIndex : preceding;
        CaptionReview.Group group = member >= 0 ? proofs[member] : null;
        // A tick may jump across a very short first member. Start the group only if its
        // beginning has not been shown as part of a different screen.
        if (group != null && group.first != group.last && (landing
                || before < cues.get(group.first).startMs && (held == null || held.last < group.first))) {
            CaptionCue screen = CaptionReview.combined(cues, group.first, group.last);
            if (position >= screen.startMs && position < screen.endMs) {
                if (landing && position > screen.startMs + 350 && (screen.endMs - position) / speed < 650) {
                    skipUntil = screen.endMs;
                    return held = null;
                }
                if (CaptionRhythm.units(group.text) * 1000 * speed <= 9 * (screen.endMs - screen.startMs)
                        && (layout == null || layout.penalty(screen.text, group.text) < CaptionRhythm.OVERFLOW_PENALTY)) {
                    return held = new Line(group.first, group.last, screen, group.text, true,
                            proofCache.get(group.first), false, false);
                }
            }
        }
        if (raw == null || group != null && group.first != group.last && rawIndex == group.last
                && position >= raw.speechEndMs) return held = null;
        if (landing && position > raw.startMs + 350 && (raw.endMs - position) / speed < 650) {
            skipUntil = raw.endMs;
            return held = null;
        }
        // Independent speakers can begin at precisely the same millisecond. The
        // lookup picks the last ID. Keep the earlier voice until its own boundary.
        if (raw.breakBefore && group == null && rawIndex > 0 && cues.get(rawIndex-1).startMs == raw.startMs) {
            Line together = simultaneous(rawIndex,position,drafts,cached,proofs);
            if (together != null) return held = together;
        }
        // A late AB arriving during A cannot consume B or replay A. Finish the draft up to
        // the next shared boundary. Never let the local planner split a model-approved group.
        boolean reviewed = group != null && group.first == group.last;
        BitSet local = reviewed ? proofCache : cached;
        List<Line> parts = new ArrayList<>();
        for (int i = rawIndex; i < cues.size() && i < rawIndex+12; i++) {
            CaptionCue cue = cues.get(i);
            CaptionReview.Group proof = proofs[i];
            boolean single = proof != null && proof.first == proof.last;
            String text = single ? proof.text : drafts[i];
            boolean inline = cue.inlineMusicBefore && i == rawIndex+1 && position < raw.speechEndMs;
            if (i != rawIndex && (cue.breakBefore && !inline || cue.startMs - position >= 12000
                    || reviewed != single || !reviewed && proof != group || text == null)) break;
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

    private Line simultaneous(int last, long position, String[] drafts, BitSet cached, CaptionReview.Group[] proofs) {
        CaptionCue current = cues.get(last);
        long end = current.endMs;
        int first = last;
        while (first > 0) {
            CaptionCue other = cues.get(first-1);
            if (other.startMs != current.startMs || other.endMs <= position || proofs[first-1] != null) break;
            end = Math.min(end,other.endMs);
            first--;
        }
        if (first == last) return null;
        StringBuilder english = new StringBuilder(), target = new StringBuilder();
        boolean complete = true;
        for (int i=first; i<=last; i++) {
            if (i != first) { english.append('\n'); target.append('\n'); }
            english.append(cues.get(i).text);
            if (drafts[i] != null) target.append(drafts[i]);
            else complete = false;
        }
        boolean hit = cached.nextClearBit(first) > last;
        return new Line(first,last,new CaptionCue(current.startMs,end,english.toString()),
                complete ? target.toString() : "",false,hit,false,false);
    }
}
