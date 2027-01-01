package dev.luma.youtubetv;

import java.io.IOException;
import java.util.BitSet;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/**
 * Only for a recovery checklist. Keep at most twelve translations provisional
 * until their anchors and boundaries can be checked together. The original
 * stream does not wait here. Never remove or combine source cues.
 */
final class DraftRepair {
    private static final Pattern SHORT_HAN = Pattern.compile(CaptionText.HAN_SCRIPT + "{4}");
    private static final Pattern PUNCT = Pattern.compile("[^\\p{L}\\p{N}]");
    private final List<CaptionCue> cues;
    private final BitSet requested;
    private final int start;
    private final String[] rows;

    DraftRepair(List<CaptionCue> cues, BitSet targets) {
        this.cues = cues;
        start = targets.nextSetBit(0);
        if (start < 0 || targets.length()-start > DraftSequence.CHECKLIST_SIZE)
            throw new IllegalArgumentException("Recovery window");
        requested = (BitSet) targets.clone();
        rows = new String[targets.length()-start];
    }

    void add(int id, String text) {
        if (requested.get(id) && rows[id-start] == null) rows[id-start] = text;
    }

    private static String normalize(String s) {
        return PUNCT.matcher(s.toLowerCase(Locale.US)).replaceAll("");
    }

    // Recheck only. Repetition on either side of a real speaker or sentence
    // boundary is expected. Do not try to shorten or trim the translation.
    private static boolean sharesPhrase(String left, String right) {
        String a = normalize(left), b = normalize(right);
        int n = Math.min(a.length(),b.length());
        if (n < 3) return false;
        if (a.contains(b) || b.contains(a)) return true;
        for (int k = Math.min(48,n); k >= 4; k--)
            if (a.regionMatches(a.length()-k,b,0,k)) return true;
        if (n == 4) {
            String phrase = a.length()==4 ? a : b;
            String other = a.length()==4 ? b : a;
            return SHORT_HAN.matcher(phrase).matches()
                    && (other.contains(phrase.substring(0,3)) || other.contains(phrase.substring(1)));
        }
        return false;
    }

    BitSet publish(TranslationService.Sink sink, CaptionAudit.Exchange trace) throws IOException {
        BitSet separate = new BitSet();
        for (int i=0;i<rows.length;i++) {
            int id = start+i;
            if (!requested.get(id)) continue;
            if (rows[i] == null) {
                separate.set(id);
                for (int k=i-1;k>=0 && k>=i-2 && rows[k]!=null;k--) {
                    if (!DraftSequence.continuation(cues,start+k,start+k+1)) break;
                    separate.set(start+k);
                }
            } else if (i>0 && rows[i-1]!=null && DraftSequence.continuation(cues,id-1,id)
                    && sharesPhrase(rows[i-1],rows[i])
                    && !sharesPhrase(cues.get(id-1).text,cues.get(id).text)) {
                separate.set(id-1,id+1);
            }
        }
        for (int i=0;i<rows.length;i++) {
            if (rows[i]==null) continue;
            if (!separate.get(start+i)) sink.accept(start+i,rows[i]);
            else if (trace != null) trace.row(start+i,1,rows[i],"confirm_individually",null);
        }
        return separate;
    }
}
