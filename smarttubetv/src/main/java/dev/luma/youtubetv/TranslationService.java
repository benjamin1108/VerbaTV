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

    TranslationService() { this(null); }
    TranslationService(List<CaptionCue> cues) { this.cues = cues; }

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
        String instructions = CaptionPrompts.instructions(s.targetLanguage, review, anchored);
        StringBuilder input = new StringBuilder(source).append('\n');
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
        JSONObject body = new JSONObject();
        if (s.provider == TranslationSettings.Provider.GEMINI) {
            body.put("systemInstruction", parts(instructions))
                    .put("contents", new JSONArray().put(parts(input.toString()).put("role", "user")))
                    .put("generationConfig", new JSONObject().put("responseMimeType", "application/json"));
        } else {
            body.put("model", s.model).put("stream", true)
                    .put("messages", new JSONArray()
                            .put(new JSONObject().put("role", "system").put("content", instructions))
                            .put(new JSONObject().put("role", "user").put("content", input.toString())));
            if (s.provider != null) body.put("enable_thinking", false);
            if (s.model.startsWith("deepseek-v4")) body.put("max_tokens", 65536);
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
        stream(s, source, targets, first, sink, null);
    }

    void review(TranslationSettings s, String source, BitSet targets, ReviewSink sink) throws IOException {
        stream(s, source, targets, targets.nextSetBit(0), null, sink);
    }

    private void stream(TranslationSettings s, String source, BitSet targets, int first,
                        Sink sink, ReviewSink groups) throws IOException {
        boolean review = groups != null;
        check(s);
        if (!s.isConfigured()) throw new IOException("请先设置翻译密钥并选择模型。");
        s.requireCurrent();
        HttpsURLConnection call = (HttpsURLConnection) s.completionUrl().openConnection();
        connection = call;
        try {
            // 单句补译没有相邻 ID 可串位，要求复述英文反而会导致不必要的重试。
            int count = targets.cardinality();
            boolean anchored = !review && cues != null && count > 1 && count <= 12 && targets.nextSetBit(0) == first;
            byte[] request = payload(s, source, targets, first, review, anchored);
            if (trace != null) trace.request = new String(request, StandardCharsets.UTF_8);
            call.setConnectTimeout(10000);
            call.setReadTimeout(90000);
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
            int status = call.getResponseCode();
            if (trace != null) trace.http = status;
            if (status < 200 || status >= 300) throw new HttpError(status, call.getHeaderField("Retry-After"));
            Rows rows = review ? new Rows(targets, (start, end, text) -> {
                check(s);
                s.requireCurrent();
                groups.accept(start, end, text);
            }, trace) : new Rows(targets, (id, text) -> {
                check(s);
                s.requireCurrent();
                sink.accept(id, text);
            }, trace, anchored ? cues : null);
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
                        if (!event(data.toString(), rows) || rows.missing.isEmpty()) break;
                        data.setLength(0);
                    }
                }
                if (line == null && data.length() > 0) event(data.toString(), rows);
            }
            if (!rows.missing.isEmpty()) throw new IncompleteReply();
        } catch (JSONException malformed) {
            throw new IOException("字幕流格式错误。");
        } finally {
            connection = null;
            call.disconnect();
        }
    }

    private static boolean event(String data, Rows rows) throws JSONException, IOException {
        if ("[DONE]".equals(data)) return false;
        JSONObject event = new JSONObject(data);
        if (event.has("error")) throw new IOException("字幕服务中断。");
        JSONArray choices = event.optJSONArray("choices");
        if (choices != null && choices.length() > 0) {
            JSONObject choice = choices.getJSONObject(0);
            JSONObject delta = choice.optJSONObject("delta");
            if (delta != null && delta.opt("content") instanceof String) rows.feed(delta.getString("content"));
            return choice.isNull("finish_reason");
        }
        JSONArray candidates = event.optJSONArray("candidates");
        if (candidates != null && candidates.length() > 0) {
            JSONObject candidate = candidates.getJSONObject(0);
            JSONObject content = candidate.optJSONObject("content");
            JSONArray parts = content == null ? null : content.optJSONArray("parts");
            if (parts != null) {
                for (int i = 0; i < parts.length(); i++) {
                    JSONObject part = parts.getJSONObject(i);
                    if (!part.optBoolean("thought") && part.opt("text") instanceof String) rows.feed(part.getString("text"));
                }
            }
            return candidate.isNull("finishReason");
        }
        return true;
    }

    // SSE 分块可以落在引号、转义符或半条字幕中间。只解析已经闭合的单行或完整分组，不等待外层数组。
    static final class Rows {
        private final Sink sink;
        private final ReviewSink groups;
        private int previousEnd = -1;
        private final CaptionAudit.Exchange trace;
        private final List<CaptionCue> cues;
        final BitSet missing;
        private final StringBuilder row = new StringBuilder();
        private boolean quoted, escaped;

        Rows(BitSet targets, Sink sink) {
            this(targets, sink, null, null);
        }

        Rows(BitSet targets, Sink sink, CaptionAudit.Exchange trace, List<CaptionCue> cues) {
            this(targets, sink, null, trace, cues);
        }

        Rows(BitSet targets, ReviewSink groups, CaptionAudit.Exchange trace) {
            this(targets, null, groups, trace, null);
        }

        private Rows(BitSet targets, Sink sink, ReviewSink groups, CaptionAudit.Exchange trace, List<CaptionCue> cues) {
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
                if (!quoted && c == '[') row.setLength(0);
                if (row.length() == 0 && c != '[') continue;
                if (row.length() > MAX_CUE_CHARS * 20) throw new IOException("字幕行过长。");
                row.append(c);
                if (escaped) escaped = false;
                else if (quoted && c == '\\') escaped = true;
                else if (c == '"') quoted = !quoted;
                else if (!quoted && c == ']') {
                    deliver();
                    row.setLength(0);
                }
            }
        }

        private void deliver() throws IOException {
            try {
                JSONArray pair = new JSONArray(row.toString());
                int valueIndex = pair.length() - 1;
                if (valueIndex != (groups != null || cues != null ? 2 : 1)
                        || !(pair.get(0) instanceof Integer) || !(pair.get(valueIndex) instanceof String)) return;
                int id = pair.getInt(0);
                if (id < 0 || !missing.get(id)) return;
                String value = pair.getString(valueIndex).trim();
                if (value.isEmpty() || value.length() > MAX_CUE_CHARS * 3) return;
                if (groups != null) {
                    if (!(pair.get(1) instanceof Integer) || id <= previousEnd) return;
                    int last = pair.getInt(1);
                    // Never accept a group across a gap, a previous group or the edge of this batch.
                    if (last < id || last >= missing.nextClearBit(id)) return;
                    groups.accept(id, last, value);
                    missing.clear(id, last + 1);
                    previousEnd = last;
                } else {
                    if (cues != null && !anchor(cues.get(id).text).equals(pair.get(1))) return;
                    if ("=".equals(value) || value.indexOf('|') >= 0) return;
                    sink.accept(id, value);
                    missing.clear(id);
                }
            } catch (JSONException ignored) {
                // 格式损坏的行留在待补集合，不丢弃其他已经返回的编号。
            }
        }
    }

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
