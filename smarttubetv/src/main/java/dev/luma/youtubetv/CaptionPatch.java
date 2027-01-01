package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.ArrayList;
import java.util.List;
import java.util.Locale;
import java.util.regex.Pattern;

/** Immutable bilingual input and a sparse, validated result. Neither contains a mutable player clock. */
final class CaptionPatch {
    static final int MAX_OUTPUT = 128 * 1024;
    // Bound temporary JSON allocations on TVs. Provider context limits are also enforced by the service.
    private static final int MAX_INPUT = 512 * 1024;
    private static final int MAX_CHANGES = 96;
    static final Pattern REASON = Pattern.compile("repeat|meaning|missing|alignment|term");
    private static final Pattern PUNCT = Pattern.compile("[^\\p{L}\\p{N}]");
    private final List<CaptionCue> cues;
    private final String[] drafts;
    private final String language;
    final String input, version, identity;
    private final String metadata;
    final int limit;

    static final class Invalid extends IOException {
        final String reason;
        Invalid(String reason) { super(reason); this.reason = reason; }
    }

    static String digest(String text) {
        try {
            byte[] bytes = MessageDigest.getInstance("SHA-256").digest(text.getBytes(StandardCharsets.UTF_8));
            StringBuilder out = new StringBuilder(64);
            for (byte b : bytes) out.append(Character.forDigit((b >>> 4) & 15, 16)).append(Character.forDigit(b & 15, 16));
            return out.toString();
        } catch (NoSuchAlgorithmException impossible) { throw new IllegalStateException(impossible); }
    }

    static CaptionPatch create(List<CaptionCue> cues, String[] drafts, String language,
                               String title, String channel) throws Invalid {
        return create(cues, drafts, language, title, channel, MAX_INPUT);
    }

    static CaptionPatch create(List<CaptionCue> cues, String[] drafts, String language,
                               String title, String channel, int budget) throws Invalid {
        return new CaptionPatch(cues, drafts, language, title, channel, Math.min(budget, MAX_INPUT));
    }

    private CaptionPatch(List<CaptionCue> src, String[] translated, String target,
                         String title, String channel, int budget) throws Invalid {
        if (src.isEmpty() || src.size() != translated.length) throw new Invalid("incomplete");
        if ((long)src.size() * 20 > budget) throw new Invalid("context");
        cues = new ArrayList<>(src);
        drafts = translated.clone();
        language = target;
        limit = Math.min(MAX_CHANGES, Math.max(2, cues.size() / 3));
        StringBuilder text = new StringBuilder();
        StringBuilder hints = new StringBuilder();
        text.append("Target language: ").append(JSONObject.quote(target))
                .append("\nVideo title: ").append(label(title)).append("\nChannel: ").append(label(channel)).append("\n");
        metadata = text.toString();
        text.append("All paired rows [ID,startMs,endMs,English,draft]:\n");
        for (int i = 0; i < cues.size(); i++) {
            CaptionCue c = cues.get(i);
            if (drafts[i] == null || drafts[i].trim().isEmpty() || c == null || c.text == null || c.text.isEmpty()
                    || c.endMs <= c.startMs) throw new Invalid("incomplete");
            text.append(new JSONArray().put(i).put(c.startMs).put(c.endMs).put(c.text).put(drafts[i])).append('\n');
            if (!CaptionReview.sameNumbers(c.text, drafts[i])) {
                hints.append("digit_mismatch ID ").append(i).append('\n');
                if (i > 0 && !CaptionReview.sameNumbers(cues.get(i-1).text,drafts[i-1])
                        && CaptionReview.sameNumbers(cues.get(i-1).text,drafts[i])
                        && CaptionReview.sameNumbers(c.text,drafts[i-1])) {
                    hints.append("adjacent_number_transfer IDs ").append(i-1).append(',').append(i).append('\n');
                }
            }
            if (i > 0 && overlap(key(drafts[i-1]), key(drafts[i])) &&
                    !overlap(key(cues.get(i-1).text), key(c.text))) {
                hints.append("adjacent_overlap IDs ").append(i-1).append(',').append(i).append('\n');
            }
            if (CaptionReview.missingNegation(c.text, drafts[i])) {
                hints.append("possible_negation_loss ID ").append(i).append('\n');
            }
            if (text.length() + hints.length() > budget || Thread.currentThread().isInterrupted()) throw new Invalid("context");
        }
        if (hints.length() > 0) text.append("Check these possible issues in context; they are not verdicts:\n").append(hints);
        text.append("最多标记 ").append(Math.min(CaptionRepairs.MAX_ROWS,limit))
                .append(" 个编号。优先核对最确定的实质问题；若存在跨多行的连续串位，请把从串位起点到恢复对齐终点的全部受影响编号完整标出。\n");
        identity = digest("review-issues-v2\n" + CaptionRepairs.AUDIT + "\n" + CaptionRepairs.CORRECT + "\n" + text);
        version = identity.substring(0, 12);
        text.append("version: ").append(version).append("\nOnly report clear errors. Return JSON.\n")
                .append("{\"version\":\"").append(version).append("\",\"issues\":[]}");
        if (text.length() + CaptionRepairs.AUDIT.length() > budget) throw new Invalid("context");
        input = text.toString();
    }

    private static String label(String s) {
        return JSONObject.quote(s == null ? "" : s.substring(0, Math.min(s.length(), 300)));
    }

    String instructions() { return CaptionRepairs.AUDIT; }

    static final class Result {
        final int count;
        final String document;
        private final String[] replacements;

        private Result(String[] replacements, int count, String document) {
            this.replacements = replacements;
            this.count = count;
            this.document = document;
        }

        String text(int i, String[] original) {
            return replacements[i] == null ? original[i] : replacements[i];
        }
    }

    boolean linked(int right) {
        if (right<=0 || right>=cues.size()) return false;
        CaptionCue before=cues.get(right-1),after=cues.get(right);
        if (after.startMs<before.startMs || after.startMs-before.speechEndMs>740
                || SpeechCues.startsTurn(after.text)) return false;
        String a=before.text,b=after.text,x=drafts[right-1],y=drafts[right];
        return CaptionReview.carriesNumber(a) && CaptionReview.carriesNumber(b)
                && !CaptionReview.sameNumbers(a,x) && !CaptionReview.sameNumbers(b,y)
                && CaptionReview.sameNumbers(a,y) && CaptionReview.sameNumbers(b,x);
    }

    CaptionLinks links(String raw)throws Invalid {
        CaptionScope.Document doc=new CaptionScope.Document(raw,version);
        if (!doc.issues)throw new Invalid("format");
        repairs(doc); // Scope, ordering and bounds are mandatory before checking any neighbor.
        return new CaptionLinks(this,doc.rows,cues,drafts,MAX_INPUT);
    }

    CaptionChoices choices(Result result) throws Invalid {
        return new CaptionChoices(this,result,cues,drafts,MAX_INPUT);
    }

    CaptionRepairs repairs(String raw) throws Invalid {
        CaptionScope.Document doc = new CaptionScope.Document(raw,version);
        if (!doc.issues) throw new Invalid("format");
        return repairs(doc);
    }

    CaptionRepairs repairs(CaptionScope.Document doc) throws Invalid {
        return new CaptionRepairs(this,doc.rows,cues,drafts,metadata,MAX_INPUT);
    }

    CaptionScope scope(String raw) throws Invalid {
        CaptionScope.Document doc = new CaptionScope.Document(raw,version);
        if (doc.issues || doc.replacements || doc.choices) throw new Invalid("format");
        return doc.findings ? new CaptionScope(this,doc.rows,cues,drafts,metadata,MAX_INPUT) : null;
    }

    Result validate(String raw) throws Invalid {
        return validate(raw, null);
    }

    Result validate(String raw, CaptionScope scope) throws Invalid {
        if (scope != null && !scope.boundTo(this)) throw new Invalid("stale");
        CaptionScope.Document doc = new CaptionScope.Document(raw,version);
        if (!doc.edits()) throw new Invalid("format");
        try {
            JSONArray edits = doc.rows;
            if (edits.length() > limit) throw new Invalid("too_many");
            String[] replacements = new String[drafts.length];
            JSONArray canonical = new JSONArray();
            int last = -1;
            for (int index = 0; index < edits.length(); index++) {
                JSONArray row = edits.getJSONArray(index);
                if (row.length() != 3 || !(row.get(0) instanceof Integer) || !(row.get(1) instanceof String)
                        || !(row.get(2) instanceof String)) throw new Invalid("row");
                int i = row.getInt(0);
                if (i <= last || i >= drafts.length) throw new Invalid("id");
                if (scope != null && !scope.permits(i)) throw new Invalid("scope");
                last = i;
                String reason = row.getString(1), text = row.getString(2);
                String checked = checkedText(i,text);
                if (checked == null) continue;
                replacements[i] = checked;
                canonical.put(new JSONArray().put(i).put(reason).put(checked));
            }
            Result result = new Result(replacements, canonical.length(),
                    new JSONObject().put("version",version).put("edits",canonical).toString());
            for (int i=1; i<drafts.length; i++) {
                if (replacements[i-1] == null && replacements[i] == null) continue;
                if ((replacements[i-1]==null || replacements[i]==null) && linked(i))
                    throw new Invalid("incomplete_pair");
                if (introducesEcho(i, result)) throw new Invalid("echo");
            }
            return result;
        } catch (JSONException badJson) { throw new Invalid("format"); }
    }

    // Reject malformed standalone edits before spending more calls. Cross-row
    // coverage and echoes are checked again after all responses arrive.
    String checkedText(int i, String text) throws Invalid {
        if (i<0 || i>=drafts.length) throw new Invalid("id");
        if (!CaptionText.hasTranslation(text) || !CaptionText.speech(text).equals(text.trim()))
            throw new Invalid("text");
        text=text.trim();
        if (drafts[i].equals(text)) return null;
        CaptionReview.Check checked=CaptionReview.check(cues,i,drafts[i],text,language);
        if (checked.text==null) throw new Invalid(checked.reason);
        return checked.text;
    }

    private static String key(String s) { return PUNCT.matcher(s.toLowerCase(Locale.US)).replaceAll(""); }

    private boolean introducesEcho(int right, Result result) {
        if (repeatsAtCut(right,result)) return true;
        String a = key(result.text(right-1,drafts)), b = key(result.text(right,drafts));
        if (!overlap(a,b)) return false;
        String enA = key(cues.get(right-1).text), enB = key(cues.get(right).text);
        if (enA.equals(enB) || overlap(enA,enB)) return false;
        String oldA=key(drafts[right-1]),oldB=key(drafts[right]);
        // Shortening a partially repeated sentence to a copy of the previous
        // sentence would erase its only new fact, even if there was overlap before.
        if (a.equals(b) && !oldA.equals(oldB)) return true;
        return !overlap(oldA,oldB);
    }

    // A short phrase may already be carried over to the following draft. Do
    // not duplicate it a second time on the left of that very same cut. This
    // rejects a proposal; it never deletes words or changes the source clock.
    private boolean repeatsAtCut(int right, Result result) {
        if (result.replacements[right-1]==null || result.replacements[right]!=null) return false;
        CaptionCue a=cues.get(right-1),b=cues.get(right);
        long gap=b.startMs-a.speechEndMs;
        if (gap<0 || gap>CaptionRhythm.BRIDGE_MS || b.breakBefore
                || SpeechCues.startsTurn(b.text) || SpeechCues.endsSentence(a.text)) return false;
        String old=key(drafts[right-1]),next=key(drafts[right]),now=key(result.replacements[right-1]);
        for (int n=Math.min(6,Math.min(next.length(),now.length()/2));n>=2;n--) {
            String tail=now.substring(now.length()-n);
            if (!tail.matches(CaptionText.HAN_SCRIPT + "+") || !old.contains(tail) || old.endsWith(tail)) continue;
            int nextAt=next.indexOf(tail);
            if (nextAt<0 || nextAt>1 || occurrences(now,tail)<=occurrences(old,tail)) continue;
            // Do not veto emphasis when the English speaker repeats a word
            // twice in the first piece and carries it over to the next piece.
            String[] from=a.text.toLowerCase(Locale.US).split("[^\\p{L}\\p{N}]+");
            String to=" "+b.text.toLowerCase(Locale.US).replaceAll("[^\\p{L}\\p{N}]+"," ")+" ";
            java.util.HashSet<String> words=new java.util.HashSet<>();
            for (String word : from)
                if (word.length()>1 && !words.add(word) && to.contains(" "+word+" ")) return false;
            return true;
        }
        return false;
    }

    private static int occurrences(String text,String part) {
        int hits=0;
        for(int p=text.indexOf(part);p>=0;p=text.indexOf(part,p+part.length())) hits++;
        return hits;
    }

    // An overlap is a reason to present both bilingual lines to the reviewer,
    // never permission to delete or rewrite source text or an unmentioned ID.
    boolean overlapChanged(int right, Result result) {
        if (right<1 || right>=cues.size()
                || result.replacements[right-1]==null && result.replacements[right]==null) return false;
        String a=key(drafts[right-1]),b=key(drafts[right]);
        return Math.min(a.length(),b.length())>=4 && overlap(a,b,4)
                && !overlap(key(cues.get(right-1).text),key(cues.get(right).text),4)
                && !overlap(key(result.text(right-1,drafts)),key(result.text(right,drafts)),4);
    }

    private static boolean overlap(String a, String b) { return overlap(a,b,5); }

    private static boolean overlap(String a, String b, int threshold) {
        if (a.isEmpty() || b.isEmpty()) return false;
        if (a.equals(b)) return true;
        int min = Math.min(a.length(), b.length());
        if (min < threshold) return false;
        if (a.contains(b) || b.contains(a)) return true;
        for (int n = Math.min(min, 48); n >= threshold; n--)
            if (a.regionMatches(a.length()-n, b, 0, n)) return true;
        return false;
    }

    /** Choose text only at the start of an existing screen, even for a multi-cue screen. */
    static final class Screens {
        private CaptionWindow.Line source, shown;
        private Result revision;
        private int lastVisible=-1, deferThrough=-1;

        void reset() {
            source=shown=null;
            lastVisible=deferThrough=-1;
            revision=null;
        }

        CaptionWindow.Line present(CaptionWindow.Line line, Result changes, String[] drafts, boolean cacheHit) {
            if (line == source) return shown;
            if (line != null && line.index <= lastVisible) reset();
            source = shown = line;
            if (line == null) return null;
            int previous=lastVisible;
            lastVisible=line.last;
            if (changes == null || line.text.isEmpty()) return line;
            if (revision != changes) {
                revision=changes;
                deferThrough=-1;
                // Adjacent replacements can move words across the cut. If any
                // part is already visible in the draft, finish that run together.
                if (previous>=0 && changes.replacements[previous]!=null) {
                    deferThrough=previous;
                    while (deferThrough+1<drafts.length && changes.replacements[deferThrough+1]!=null)
                        deferThrough++;
                }
            }
            if (line.last<=deferThrough) return line;
            boolean touched = false;
            String text = null;
            for (int i=line.index; i<=line.last; i++) {
                if (drafts[i] == null) return line;
                touched |= i>deferThrough && changes.replacements[i] != null;
                String part = i<=deferThrough ? drafts[i] : changes.text(i, drafts);
                text = text == null ? part : line.cue.text.indexOf('\n') >= 0 ? text + "\n" + part
                        : CaptionRhythm.join(text,part);
            }
            if (touched) shown = new CaptionWindow.Line(line.index,line.last,line.cue,text,true,cacheHit,false,false);
            return shown;
        }
    }
}
