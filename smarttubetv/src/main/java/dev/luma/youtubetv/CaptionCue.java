package dev.luma.youtubetv;

public final class CaptionCue {
    public final long startMs;
    public final long endMs;
    // The display tail may borrow silence. A reviewed group must end at the speech boundary.
    final long speechEndMs;
    public final String text;
    final int sourceFrom, sourceTo;
    final boolean estimated, breakBefore;
    // Raw ASR only. An untimed carried VTT row was independently observed on both sides.
    final boolean carriedWindow;
    final CaptionCue left, right;

    public CaptionCue(long startMs, long endMs, String text) {
        this(startMs, endMs, text, -1, -1, false, false, null, null);
    }

    CaptionCue(long startMs, long endMs, String text, int first, int last, boolean estimated,
               boolean breakBefore, CaptionCue left, CaptionCue right) {
        this(startMs, endMs, text, first, last, estimated, breakBefore, left, right, endMs);
    }

    CaptionCue(long startMs, long endMs, String text, int first, int last, boolean estimated,
               boolean breakBefore, CaptionCue left, CaptionCue right, long speechEndMs) {
        this(startMs, endMs, text, first, last, estimated, breakBefore, left, right, speechEndMs, false);
    }

    static CaptionCue carried(CaptionCue event) {
        return new CaptionCue(event.startMs, event.endMs, event.text, -1, -1, false, false,
                null, null, event.endMs, true);
    }

    private CaptionCue(long startMs, long endMs, String text, int first, int last, boolean estimated,
                       boolean breakBefore, CaptionCue left, CaptionCue right, long speechEndMs, boolean carriedWindow) {
        this.carriedWindow = carriedWindow;
        this.startMs = startMs;
        this.speechEndMs = speechEndMs;
        this.endMs = endMs;
        this.text = text;
        this.sourceFrom = first;
        this.sourceTo = last;
        this.estimated = estimated;
        this.breakBefore = breakBefore;
        this.left = left;
        this.right = right;
    }
}
