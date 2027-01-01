package dev.luma.youtubetv;

public final class CaptionCue {
    public final long startMs;
    public final long endMs;
    // The display tail may borrow silence. A reviewed group must end at the speech boundary.
    final long speechEndMs;
    public final String text;
    final int sourceFrom, sourceTo;
    final boolean estimated, breakBefore;
    // Platform fragments have no envelope. File events are disqualified from
    // implicit reconstruction unless the decoder found a rolling layout.
    enum Event { FRAGMENT, TIMED, HOLD, CARRIED }
    final Event event;
    // Raw ASR only. An untimed carried VTT row was independently observed on both sides.
    final boolean carriedWindow;
    // Its explicit word start follows a previous word inside the same provider window.
    final boolean interiorWord;
    // A presentation hint only. The hard break and both source IDs remain intact.
    final boolean inlineMusicBefore;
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
        this(startMs, endMs, text, first, last, estimated, breakBefore, left, right, speechEndMs, Event.FRAGMENT, false);
    }

    static CaptionCue carried(CaptionCue event) {
        return new CaptionCue(event.startMs, event.endMs, event.text, -1, -1, false, false,
                null, null, event.endMs, Event.CARRIED, false);
    }

    static CaptionCue interior(long start, long end, String word) {
        return new CaptionCue(start, end, word, -1, -1, false, false, null, null, end, Event.TIMED, true);
    }

    static CaptionCue timed(long start, long end, String text) {
        return new CaptionCue(start, end, text, -1, -1, false, false, null, null, end, Event.TIMED, false);
    }

    static CaptionCue hold(CaptionCue cue) {
        return new CaptionCue(cue.startMs, cue.endMs, cue.text, -1, -1, false, false, null, null,
                cue.endMs, Event.HOLD, false);
    }

    private CaptionCue(long startMs, long endMs, String text, int first, int last, boolean estimated,
                       boolean breakBefore, CaptionCue left, CaptionCue right, long speechEndMs, Event event,
                       boolean interiorWord) {
        this(startMs, endMs, text, first, last, estimated, breakBefore, left, right, speechEndMs,
                event, interiorWord, false);
    }

    CaptionCue withInlineMusic() {
        return new CaptionCue(startMs, endMs, text, sourceFrom, sourceTo, estimated, breakBefore, left, right,
                speechEndMs, event, interiorWord, true);
    }

    private CaptionCue(long startMs, long endMs, String text, int first, int last, boolean estimated,
                       boolean breakBefore, CaptionCue left, CaptionCue right, long speechEndMs, Event event,
                       boolean interiorWord, boolean inlineMusicBefore) {
        this.inlineMusicBefore = inlineMusicBefore;
        this.interiorWord = interiorWord;
        this.event = event;
        this.carriedWindow = event == Event.CARRIED;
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
