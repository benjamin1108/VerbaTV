package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.IOException;
import java.io.InputStreamReader;
import java.io.InterruptedIOException;
import java.io.OutputStream;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.List;
import java.util.concurrent.Executor;
import javax.net.ssl.HttpsURLConnection;

/** 一次请求只写入指定的时间轴编号。流中断时，已经交付的整条字幕仍然有效。 */
final class TranslationService {
    static final int MAX_CUE_CHARS = 4000;
    private static final int MAX_EVENT = 1024 * 1024;
    private volatile boolean cancelled;
    private volatile HttpsURLConnection connection;
    private final List<CaptionCue> cues;
    CaptionAudit.Exchange trace;
    final List<CaptionAudit.Exchange> earlier = new ArrayList<>();
    int localizedCalls;
    boolean needsDraftChecklist;
    Sink preview;
    private final boolean recovering;
    BitSet separate;

    TranslationService() { this(null); }
    TranslationService(List<CaptionCue> cues) { this(cues,false); }

    TranslationService(List<CaptionCue> cues, boolean recovering) {
        this.cues = cues;
        this.recovering = recovering;
    }

    interface Sink { void accept(int id, String text) throws IOException; }

    interface ReviewSink { void accept(int first, int last, String text) throws IOException; }

    static String transcript(List<CaptionCue> cues, int start, int end) {
        StringBuilder source = new StringBuilder();
        for (int i = start; i < end; i++) {
            String text = cues.get(i).text;
            CaptionCue cue = cues.get(i);
            if (text.length() > MAX_CUE_CHARS) continue;
            source.append(new JSONArray().put(i).put(cue.startMs).put(cue.speechEndMs).put(text)
                    .put(cue.breakBefore ? 1 : 0).put(cue.estimated ? 1 : 0)).append('\n');
        }
        return source.toString();
    }

    private static void ranges(StringBuilder out, BitSet ids, int start, int end) {
        for (int i = ids.nextSetBit(start); i >= 0 && i < end;) {
            int next = Math.min(ids.nextClearBit(i), end);
            out.append(' ').append(i);
            if (next > i + 1) out.append('-').append(next - 1);
            i = ids.nextSetBit(next);
        }
    }

    // 短批次给每行带上原文末尾两个词，防止模型把半句话吞到上一行后继续顺排编号。
    private static String anchor(String text) {
        int last = text.lastIndexOf(' ');
        int start = last < 0 ? 0 : text.lastIndexOf(' ', last-1) + 1;
        return text.substring(Math.max(start, text.length()-48));
    }

    private byte[] payload(TranslationSettings s, String source, BitSet ids, int first, boolean review,
                           boolean anchored) throws JSONException {
        String instructions;
        StringBuilder input = new StringBuilder();
        if (recovering && (anchored || ids.cardinality()==1)) {
            instructions = anchored ? CaptionPrompts.recovery(s.targetLanguage) : CaptionPrompts.fragment(s.targetLanguage);
            input.append("Excerpt. Independent source fragments [ID,English]\n");
            for (int i = ids.nextSetBit(0); i >= 0; i = ids.nextSetBit(i+1))
                input.append(new JSONArray().put(i).put(cues.get(i).text)).append('\n');
        } else {
            instructions = CaptionPrompts.instructions(s.targetLanguage, review, anchored);
            input.append(source).append('\n');
        }
        if (anchored) {
            JSONArray checklist = new JSONArray();
            for (int i = ids.nextSetBit(0); i >= 0; i = ids.nextSetBit(i+1))
                checklist.put(new JSONArray().put(i).put(anchor(cues.get(i).text)));
            input.append("Checklist [ID,end words]: ").append(checklist).append('\n');
        }
        input.append(review ? "Review ONLY these IDs, in this order (inclusive ranges):"
                : "Translate ONLY these IDs, in this order (inclusive ranges):");
        ranges(input, ids, first, ids.length());
        ranges(input, ids, 0, first);
        return encode(s, instructions, input.toString());
    }

    private static int countEditableIds(String input) {
        int tag = input.lastIndexOf("\n可改编号 [");
        if (tag < 0) return 0;
        int close = input.indexOf(']', tag);
        if (close <= tag + 7) return 0;
        String list = input.substring(tag + 7, close).trim();
        if (list.isEmpty()) return 0;
        int commas = 0;
        for (int i = 0; i < list.length(); i++) if (list.charAt(i) == ',') commas++;
        return commas + 1;
    }

    private byte[] encode(TranslationSettings s, String instructions, String input) throws JSONException {
        JSONObject body = new JSONObject();
        if (s.provider == TranslationSettings.Provider.GEMINI) {
            body.put("systemInstruction", parts(instructions))
                    .put("contents", new JSONArray().put(parts(input).put("role", "user")))
                    .put("generationConfig", new JSONObject().put("responseMimeType", "application/json"));
        } else {
            body.put("model", s.model).put("stream", true)
                    .put("messages", new JSONArray()
                            .put(new JSONObject().put("role", "system").put("content", instructions))
                            .put(new JSONObject().put("role", "user").put("content", input)));
            if (s.provider != null) body.put("enable_thinking", false);
            if (trace != null && s.provider != null)
                body.put("stream_options", new JSONObject().put("include_usage", true));
            if (s.model.startsWith("deepseek-v4")) body.put("max_tokens", 65536);
            // Only the measured profile supports this combination. Keep the first
            // translation streaming and limit deliberation to a few marked lines.
            if (s.provider == TranslationSettings.Provider.DASHSCOPE_CN
                    && s.model.equals("deepseek-v4.1-flash-1214")) {
                if (CaptionRepairs.CORRECT.equals(instructions)) {
                    if (countEditableIds(input) > 2) {
                        body.put("enable_thinking", false)
                                .put("response_format", new JSONObject().put("type", "json_object"))
                                .put("max_tokens", 4096);
                    } else {
                        body.put("enable_thinking", true).put("max_tokens", 4096);
                    }
                }
                if (CaptionRepairs.AUDIT.equals(instructions) || CaptionChoices.CHECK.equals(instructions)
                        || CaptionLinks.CONFIRM.equals(instructions))
                    body.put("response_format",new JSONObject().put("type","json_object")).put("max_tokens",4096);
            }
        }
        return body.toString().getBytes(StandardCharsets.UTF_8);
    }

    private static JSONObject parts(String text) throws JSONException {
        return new JSONObject().put("parts", new JSONArray().put(new JSONObject().put("text", text)));
    }

    void cancel(Executor closer) {
        cancelled = true;
        HttpsURLConnection call = connection;
        if (call != null) closer.execute(call::disconnect);
    }

    private void check(TranslationSettings settings) throws IOException {
        if (cancelled || Thread.currentThread().isInterrupted()) throw new InterruptedIOException();
        if (settings.superseded()) throw new TranslationSettings.AccountChanged();
    }

    void stream(TranslationSettings s, String source, BitSet targets, int first, Sink sink) throws IOException {
        if (!recovering || targets.cardinality() == 1) {
            stream(s, source, targets, first, sink, null);
            return;
        }
        DraftRepair batch = new DraftRepair(cues,targets);
        try {
            stream(s, source, targets, first, batch::add, null);
        } catch (IncompleteReply partial) {
            // Only validated rows can be published. Cancellation and HTTP
            // failures propagate normally and never start a second request.
        }
        check(s);
        s.requireCurrent();
        separate = batch.publish(sink,trace);
        if (!separate.isEmpty()) throw new IncompleteReply();
    }

    void review(TranslationSettings s, String source, BitSet targets, ReviewSink sink) throws IOException {
        stream(s, source, targets, targets.nextSetBit(0), null, sink);
    }

    private void stream(TranslationSettings s, String source, BitSet targets, int first,
                        Sink sink, ReviewSink groups) throws IOException {
        boolean review = groups != null;
        int count = targets.cardinality();
        boolean anchored = !review && cues != null && count > 1
                && count <= DraftSequence.CHECKLIST_SIZE && targets.nextSetBit(0) == first;
        // Preserve the two-column draft protocol. Some services echo a third,
        // English column. Only consume it when it matches the requested ID exactly.
        boolean optionalEcho = !review && s.provider != null && cues != null && !anchored;
        Rows rows = review ? new Rows(targets, (start, end, text) -> {
            check(s);
            s.requireCurrent();
            groups.accept(start, end, text);
        }, trace) : new Rows(targets, (id, text) -> {
            check(s);
            s.requireCurrent();
            sink.accept(id, text);
        }, trace, (anchored || optionalEcho) ? cues : null, optionalEcho);
        if (optionalEcho && count > 1) {
            rows.sequence = new DraftSequence(cues, rows.missing, first, rows.sink, trace);
            rows.sequence.preview = preview;
        }
        Response response = new Response(rows);
        try {
            send(s, payload(s, source, targets, first, review, anchored), response);
        } catch (JSONException malformed) {
            throw new IOException("字幕请求格式错误。");
        } finally {
            if (rows.sequence != null) {
                rows.sequence.finish(response.finished && !response.limited);
                needsDraftChecklist = rows.sequence.needsChecklist;
            }
        }
        if (!rows.missing.isEmpty()) throw new IncompleteReply();
    }

    // Unlike drafts, a patch has no usable prefix. Commit only after a normal stop and full validation.
    CaptionPatch.Result patch(TranslationSettings s, CaptionPatch plan) throws IOException {
        CaptionPatch.Result proposed = propose(s,plan);
        if (proposed.count==0) return proposed;
        CaptionChoices alternatives=plan.choices(proposed);
        nextPart(s);
        return alternatives.select(document(s,CaptionChoices.CHECK,alternatives.input));
    }

    private CaptionPatch.Result propose(TranslationSettings s, CaptionPatch plan) throws IOException {
        String first = document(s,plan.instructions(),plan.input);
        CaptionScope.Document diagnosis = new CaptionScope.Document(first,plan.version);
        if (diagnosis.issues) {
            CaptionLinks links=plan.links(first);
            CaptionRepairs parts;
            if (links.needed()) {
                nextPart(s);
                parts=links.resolve(document(s,CaptionLinks.CONFIRM,links.input));
            } else parts=plan.repairs(diagnosis);
            while (parts.ready() < parts.size()) {
                String input = parts.input();
                nextPart(s);
                String reply = correct(s,input);
                if (parts.size() > 1 && parts.shouldSkipSubBatch(reply)) {
                    reply = parts.skipCurrentJson();
                }
                parts.take(reply);
            }
            return parts.finish();
        }
        CaptionScope scope = plan.scope(first);
        if (scope == null) return plan.validate(first);
        if (scope.empty()) return plan.validate("{\"version\":\""+plan.version+"\",\"edits\":[]}",scope);
        // A second call is bounded to the verified findings. No new track or time data
        // from the model is accepted. Neither phase is committed until validation passes.
        nextPart(s);
        return plan.validate(document(s,CaptionScope.REPAIR,scope.input),scope);
    }

    private void nextPart(TranslationSettings s) throws IOException {
        check(s);
        s.requireCurrent();
        localizedCalls++;
        if (trace != null) {
            earlier.add(trace);
            trace = new CaptionAudit.Exchange();
        }
    }

    private String correct(TranslationSettings s,String input) throws IOException {
        try {
            return document(s,CaptionRepairs.CORRECT,input);
        } catch (EmptyBudget limit) {
            // Nothing was generated for the viewer. Allow one non-thinking
            // bounded fallback for this confirmed sub-request and revision.
            if (s.provider != TranslationSettings.Provider.DASHSCOPE_CN
                    || !s.model.equals("deepseek-v4.1-flash-1214")) throw limit;
            if (trace!=null) trace.retryReason="length_no_content";
            nextPart(s);
            Response fresh=new Response(null);
            try {
                JSONObject body=new JSONObject(new String(encode(s,CaptionRepairs.CORRECT,input),StandardCharsets.UTF_8));
                body.put("enable_thinking",false).put("max_tokens",4096);
                body.put("response_format",new JSONObject().put("type","json_object"));
                sendWithRetry(s,body.toString().getBytes(StandardCharsets.UTF_8),fresh,45000);
            } catch (JSONException malformed) { throw new IOException("精校请求格式错误。"); }
            check(s);
            s.requireCurrent();
            if (!fresh.finished) throw new IncompleteReply();
            return fresh.document.toString();
        }
    }

    private String document(TranslationSettings s,String instructions,String input) throws IOException {
        int readTimeoutMs = CaptionRepairs.CORRECT.equals(instructions) ? 60000 : 45000;
        byte[] payload;
        try {
            payload = encode(s, instructions, input);
        } catch (JSONException malformed) {
            throw new IOException("精校请求格式错误。");
        }
        Response reply = sendDocumentWithRetry(s, payload, readTimeoutMs);
        check(s);
        s.requireCurrent();
        if (!reply.finished) throw new IncompleteReply();
        return reply.document.toString();
    }

    private static boolean isTransientSocketFailure(IOException e) {
        return e instanceof java.net.SocketTimeoutException
                || e instanceof java.net.SocketException
                || e instanceof javax.net.ssl.SSLException;
    }

    private Response sendDocumentWithRetry(TranslationSettings s, byte[] payload, int readTimeoutMs) throws IOException {
        Response first = new Response(null);
        try {
            send(s, payload, first, readTimeoutMs);
            return first;
        } catch (IOException e) {
            if (cancelled || Thread.currentThread().isInterrupted() || s.superseded() || !isTransientSocketFailure(e))
                throw e;
            if (trace != null) trace.retryReason = e.getClass().getSimpleName();
            nextPart(s);
            Response retry = new Response(null);
            send(s, payload, retry, readTimeoutMs);
            return retry;
        }
    }

    private void sendWithRetry(TranslationSettings s, byte[] payload, Response target, int readTimeoutMs) throws IOException {
        try {
            send(s, payload, target, readTimeoutMs);
        } catch (IOException e) {
            if (cancelled || Thread.currentThread().isInterrupted() || s.superseded() || !isTransientSocketFailure(e)
                    || target.document.length() > 0)
                throw e;
            if (trace != null) trace.retryReason = e.getClass().getSimpleName();
            nextPart(s);
            send(s, payload, target, readTimeoutMs);
        }
    }

    private void send(TranslationSettings s, byte[] request, Response response) throws IOException {
        send(s, request, response, 90000);
    }

    private void send(TranslationSettings s, byte[] request, Response response, int readTimeoutMs) throws IOException {
        check(s);
        if (!s.isConfigured()) throw new IOException("请先设置翻译密钥并选择模型。");
        s.requireCurrent();
        HttpsURLConnection call = (HttpsURLConnection) s.completionUrl().openConnection();
        connection = call;
        try {
            if (trace != null) trace.request = new String(request, StandardCharsets.UTF_8);
            call.setConnectTimeout(10000);
            call.setReadTimeout(readTimeoutMs);
            call.setUseCaches(false);
            call.setInstanceFollowRedirects(false);
            call.setRequestMethod("POST");
            call.setDoOutput(true);
            s.authorize(call);
            call.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            call.setRequestProperty("Accept", "text/event-stream");
            call.setFixedLengthStreamingMode(request.length);
            check(s);
            try (OutputStream out = call.getOutputStream()) { out.write(request); }
            check(s);
            int status = call.getResponseCode();
            if (trace != null) trace.http = status;
            if (status < 200 || status >= 300) throw new HttpError(status, call.getHeaderField("Retry-After"));
            try (BufferedReader in = new BufferedReader(new InputStreamReader(call.getInputStream(), StandardCharsets.UTF_8))) {
                StringBuilder data = new StringBuilder();
                String line;
                while ((line = in.readLine()) != null) {
                    check(s);
                    if (line.startsWith("data:")) {
                        if (data.length() > 0) data.append('\n');
                        data.append(line.substring(5).trim());
                        if (data.length() > MAX_EVENT) throw new IOException("字幕响应异常。");
                    } else if (line.isEmpty() && data.length() > 0) {
                        if (!response.event(data.toString())) break;
                        data.setLength(0);
                    }
                }
                if (line == null && data.length() > 0) response.event(data.toString());
            }
        } catch (JSONException malformed) {
            throw new IOException("字幕流格式错误。");
        } finally {
            connection = null;
            call.disconnect();
        }
    }

    private final class Response {
        private final Rows rows;
        private final StringBuilder document;
        private boolean finished, limited;

        Response(Rows rows) {
            this.rows = rows;
            document = rows == null ? new StringBuilder() : null;
        }

        private void feed(String text) throws IOException {
            if (rows != null) {
                rows.feed(text);
                return;
            }
            if (finished || document.length() + text.length() > CaptionPatch.MAX_OUTPUT)
                throw new CaptionPatch.Invalid("size");
            if (trace != null) trace.receive(text);
            document.append(text);
        }

        private boolean finish(String reason) throws IOException {
            if (rows == null && "length".equalsIgnoreCase(reason) && document.length()==0) throw new EmptyBudget();
            if (rows == null && !"stop".equalsIgnoreCase(reason)) throw new IncompleteReply();
            if (rows != null && !"stop".equalsIgnoreCase(reason)) limited = true;
            finished = true;
            return trace != null && "stop".equals(reason);
        }

        boolean event(String data) throws JSONException, IOException {
            if ("[DONE]".equals(data)) {
                finished = true;
                return false;
            }
            JSONObject event = new JSONObject(data);
            if (event.has("error")) throw new IOException("字幕服务中断。");
            if (trace != null) trace.recordUsage(event);
            JSONArray choices = event.optJSONArray("choices");
            if (choices != null && choices.length() > 0) {
                JSONObject choice = choices.getJSONObject(0);
                JSONObject delta = choice.optJSONObject("delta");
                if (delta != null && delta.opt("content") instanceof String) feed(delta.getString("content"));
                if (!choice.isNull("finish_reason")) return finish(choice.getString("finish_reason"));
            }
            JSONArray candidates = event.optJSONArray("candidates");
            if (candidates != null && candidates.length() > 0) {
                JSONObject candidate = candidates.getJSONObject(0);
                JSONObject content = candidate.optJSONObject("content");
                JSONArray parts = content == null ? null : content.optJSONArray("parts");
                if (parts != null) {
                    for (int i = 0; i < parts.length(); i++) {
                        JSONObject part = parts.getJSONObject(i);
                        if (!part.optBoolean("thought") && part.opt("text") instanceof String) feed(part.getString("text"));
                    }
                }
                if (!candidate.isNull("finishReason")) return finish(candidate.getString("finishReason"));
            }
            return trace != null || rows == null || !rows.missing.isEmpty();
        }
    }

    // SSE 分块可以落在引号、转义符或半条字幕中间。只解析已经闭合的单行或完整分组，不等待外层数组。
    static final class Rows {
        private final Sink sink;
        private final ReviewSink groups;
        private int previousEnd = -1;
        private final CaptionAudit.Exchange trace;
        private final List<CaptionCue> cues;
        private final boolean optionalEcho;
        private DraftSequence sequence;
        final BitSet missing;
        private final StringBuilder row = new StringBuilder();
        private boolean quoted, escaped;

        Rows(BitSet targets, Sink sink) {
            this(targets, sink, null, null);
        }

        Rows(BitSet targets, Sink sink, CaptionAudit.Exchange trace, List<CaptionCue> cues) {
            this(targets, sink, null, trace, cues, false);
        }

        Rows(BitSet targets, Sink sink, CaptionAudit.Exchange trace, List<CaptionCue> cues, boolean optionalEcho) {
            this(targets, sink, null, trace, cues, optionalEcho);
        }

        Rows(BitSet targets, ReviewSink groups, CaptionAudit.Exchange trace) {
            this(targets, null, groups, trace, null, false);
        }

        private Rows(BitSet targets, Sink sink, ReviewSink groups, CaptionAudit.Exchange trace,
                     List<CaptionCue> cues, boolean optionalEcho) {
            this.optionalEcho = optionalEcho;
            this.sink = sink;
            this.groups = groups;
            this.trace = trace;
            this.cues = cues;
            missing = (BitSet) targets.clone();
        }

        void feed(String text) throws IOException {
            if (trace != null) trace.receive(text);
            for (int i = 0; i < text.length(); i++) {
                char c = text.charAt(i);
                if (!quoted && c == '[') {
                    if (sequence != null && row.length() > 1) sequence.broken(row);
                    row.setLength(0);
                }
                if (row.length() == 0 && c != '[') continue;
                if (row.length() > MAX_CUE_CHARS * 20) throw new IOException("字幕行过长。");
                row.append(c);
                if (escaped) escaped = false;
                else if (quoted && c == '\\') escaped = true;
                else if (c == '"') quoted = !quoted;
                else if (!quoted && c == ']') {
                    deliver();
                    if (sequence != null) sequence.broken(row);
                    row.setLength(0);
                }
            }
        }

        private void deliver() throws IOException {
            try {
                JSONArray pair = new JSONArray(row.toString());
                int valueIndex = pair.length() - 1;
                if (!(optionalEcho && valueIndex == 1) && valueIndex != (groups != null || cues != null ? 2 : 1)
                        || !(pair.get(0) instanceof Integer) || !(pair.get(valueIndex) instanceof String)) return;
                int id = pair.getInt(0);
                if (id < 0 || !missing.get(id)) return;
                String value = pair.getString(valueIndex).trim();
                if (value.length() > MAX_CUE_CHARS * 3) return;
                if (sequence != null && valueIndex == 1) {
                    sequence.accept(id,value,false);
                    return;
                }
                if (value.isEmpty()) return;
                if (groups != null) {
                    if (!(pair.get(1) instanceof Integer) || id <= previousEnd) return;
                    int last = pair.getInt(1);
                    // Never accept a group across a gap, a previous group or the edge of this batch.
                    if (last < id || last >= missing.nextClearBit(id)) return;
                    groups.accept(id, last, value);
                    missing.clear(id, last + 1);
                    previousEnd = last;
                } else {
                    if (cues != null && valueIndex == 2) {
                        String source = cues.get(id).text;
                        if (!(optionalEcho ? source : anchor(source)).equals(pair.get(1))) {
                            if (trace != null) trace.row(id,1,value,"source_mismatch",null);
                            return;
                        }
                    }
                    if (!CaptionText.hasTranslation(value)) {
                        if (trace != null) trace.row(id,1,value,"blank_or_marker",null);
                        return;
                    }
                    if (sequence != null) sequence.accept(id,value,true);
                    else {
                        sink.accept(id, value);
                        missing.clear(id);
                    }
                }
            } catch (JSONException ignored) {
                // 格式损坏的行留在待补集合，不丢弃其他已经返回的编号。
            }
        }
    }

    private static final class EmptyBudget extends IOException {}

    static final class IncompleteReply extends IOException {
        IncompleteReply() { super("部分字幕尚未返回。"); }
    }

    static final class HttpError extends IOException {
        final int statusCode;
        final int retryAfterSeconds;

        HttpError(int status, String retryAfter) {
            super("翻译请求失败 (HTTP " + status + ")。");
            statusCode = status;
            int seconds = 0;
            if (retryAfter != null) {
                try { seconds = Math.max(0, Integer.parseInt(retryAfter.trim())); }
                catch (NumberFormatException ignored) { }
            }
            retryAfterSeconds = seconds;
        }
    }
}
