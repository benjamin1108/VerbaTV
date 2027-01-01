package dev.luma.youtubetv;

import java.io.IOException;
import java.util.ArrayDeque;
import java.util.BitSet;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/**
 * A two-column draft gives us the order of requested IDs but no source anchor.
 * Blank slots and omitted IDs are different failures. A blank can borrow the
 * preceding clause. An omitted ID can shift the remaining unanchored suffix.
 * Only unresolved IDs stay in Rows.missing and are fetched in smaller batches.
 */
final class DraftSequence {
    static final int CHECKLIST_SIZE = 12;
    private static final int LOOK_BEHIND = 2;
    private final List<CaptionCue> cues;
    private final BitSet unseen, missing;
    private final TranslationService.Sink sink;
    private final CaptionAudit.Exchange trace;
    private final ArrayDeque<Entry> pending = new ArrayDeque<>();
    // The model can answer 0..n in order while silently absorbing phrases,
    // then close the JSON before the requested final ID. Show these drafts as
    // they arrive, but don't persist an unbound suffix until we know the end.
    private final ArrayDeque<Entry> provisional = new ArrayDeque<>();
    private final BitSet landmarks = new BitSet();
    private static final Pattern NUMBER = Pattern.compile("[0-9]+(?:[.,][0-9]+)*");
    TranslationService.Sink preview;
    private boolean fromFirst;
    private int last = -1;
    private final int first;
    private int next;
    private static final Pattern SLOT = Pattern.compile("^\\[\\s*(0|[1-9][0-9]{0,7})\\s*[,\\]]");
    private boolean shifted, started;
    boolean needsChecklist;

    private static final class Entry {
        final int id;
        final String text;
        Entry(int id, String text) { this.id = id; this.text = text; }
    }

    DraftSequence(List<CaptionCue> cues, BitSet missing, int first, TranslationService.Sink sink,
                  CaptionAudit.Exchange trace) {
        this.cues = cues;
        this.missing = missing;
        this.first = next = first;
        this.sink = sink;
        this.trace = trace;
        unseen = (BitSet) missing.clone();
        // A repeated year, item number, etc. cannot locate a row. Require an
        // unambiguous numeric span in the requested English and the same
        // complete sequence in its translation. Never infer a new ID from it.
        java.util.Map<String,Integer> owners = new java.util.HashMap<>();
        for (int i=missing.nextSetBit(0);i>=0;i=missing.nextSetBit(i+1)) {
            String n = numbers(cues.get(i).text);
            if (!n.isEmpty()) owners.put(n, owners.containsKey(n) ? -1 : i);
        }
        for (int id : owners.values()) if (id>=0) landmarks.set(id);
    }

    private static String numbers(String s) {
        Matcher m=NUMBER.matcher(s);
        StringBuilder key=new StringBuilder();
        while (m.find()) key.append('/').append(m.group());
        return key.toString();
    }

    private void publish(Entry e) throws IOException {
        sink.accept(e.id,e.text);
        missing.clear(e.id);
    }

    private void confirm() throws IOException {
        while (!provisional.isEmpty()) publish(provisional.removeFirst());
    }

    private void emit(Entry e) throws IOException {
        if (landmarks.get(e.id) && numbers(e.text).equals(numbers(cues.get(e.id).text))) {
            confirm();
            publish(e);
        } else {
            provisional.addLast(e);
            if (preview != null) preview.accept(e.id,e.text);
        }
    }

    private void flush() throws IOException {
        while (!pending.isEmpty()) emit(pending.removeFirst());
    }

    static boolean continuation(List<CaptionCue> cues, int left, int right) {
        if (right != left + 1) return false;
        CaptionCue a = cues.get(left), b = cues.get(right);
        long gap = b.startMs - a.speechEndMs;
        return gap >= 0 && gap <= CaptionRhythm.BRIDGE_MS && !b.breakBefore
                && !SpeechCues.startsTurn(b.text) && !SpeechCues.endsSentence(a.text);
    }

    private void withheld(int id, String value, String why) {
        needsChecklist = true;
        if (trace != null) trace.row(id, 1, value, why, null);
    }

    private void gap(int id) throws IOException {
        needsChecklist = true;
        // The deque contains only one uncommitted, uninterrupted phrase.
        if (!pending.isEmpty() && continuation(cues,pending.getLast().id, id)) {
            while (!pending.isEmpty()) {
                Entry e = pending.removeFirst();
                withheld(e.id, e.text, "before_missing");
            }
        } else flush();
    }

    // The ID of a syntactically broken row can still prove there was a
    // slot. It cannot authenticate the translation. Inspect only a row
    // opened outside quotes by the stream decoder, never dialogue content.
    void broken(CharSequence row) throws IOException {
        Matcher m = SLOT.matcher(row);
        if (m.find()) accept(Integer.parseInt(m.group(1)), "", false);
    }

    void accept(int id, String text, boolean anchored) throws IOException {
        if (!unseen.get(id)) return;
        if (!started) {
            // A reply starting partway through the request has no previous
            // output to absorb the missing prefix. Keep its ordered suffix.
            fromFirst = id == next;
            if (!fromFirst) needsChecklist = true;
            next = id;
            started = true;
        }
        if (id != next && !shifted) {
            gap(next);
            shifted = true;
        }
        last = id;
        unseen.clear(id);
        if (id == next) {
            next = unseen.nextSetBit(id + 1);
            if (next < 0) next = unseen.nextSetBit(0); // Resume near playhead, then wrap.
        }
        if (!CaptionText.hasTranslation(text)) {
            gap(id);
            withheld(id,text,"empty_slot");
        } else if (shifted && !anchored) {
            withheld(id,text,"unbound_after_gap");
        } else {
            if (!pending.isEmpty() && !continuation(cues,pending.getLast().id,id)) flush();
            Entry e = new Entry(id,text);
            // Never hold the first line, an imminent line or a verified source echo.
            long ahead = cues.get(id).startMs - cues.get(first).startMs;
            if (anchored || id == first || ahead >= 0 && ahead < 3000) {
                flush();
                confirm();
                publish(e);
            } else {
                if (pending.size() == LOOK_BEHIND) emit(pending.removeFirst());
                pending.addLast(e);
            }
        }
    }

    void finish(boolean complete) throws IOException {
        // A clean early end can have swallowed the last ID. A transport failure
        // alone is not evidence of that. Keep every previously completed row.
        boolean earlyEnd = complete && next >= 0 && !shifted;
        if (earlyEnd) gap(next);
        flush();
        if (earlyEnd && fromFirst && next > last && last >= 0) {
            while (!provisional.isEmpty()) {
                Entry e=provisional.removeFirst();
                withheld(e.id,e.text,"unbound_tail");
            }
        } else confirm();
    }
}
