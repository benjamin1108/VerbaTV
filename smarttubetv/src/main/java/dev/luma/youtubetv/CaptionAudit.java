package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.BitSet;
import java.util.List;
import java.util.UUID;
import java.util.logging.Logger;

/** 默认只记录失败摘要。定向诊断单独保存，不记录认证头、媒体地址或账号。 */
final class CaptionAudit {
    private static final Logger LOG = Logger.getLogger("VerbaCaptions");
    private static final int MAX_FILES = 32;
    private static final long TTL = 48 * 60 * 60 * 1000L;
    private static File directory;

    static synchronized void use(File dir) {
        directory = dir;
        try { prune(MAX_FILES); } catch (RuntimeException ignored) { }
    }

    private static void prune(int keep) {
        if (directory == null) return;
        File[] files = directory.listFiles((parent, name) -> name.startsWith("issue-") && name.endsWith(".json")
                || name.startsWith("trace-") && name.endsWith(".jsonl"));
        if (files == null) return;
        Arrays.sort(files, (a,b) -> Long.compare(b.lastModified(), a.lastModified()));
        long cutoff = System.currentTimeMillis() - TTL;
        for (int i = 0; i < files.length; i++) {
            if (i >= keep || files[i].lastModified() < cutoff) files[i].delete();
        }
    }

    private static String redact(String value, String key) {
        if (value == null || key == null || key.isEmpty()) return value;
        return value.replace(key, "[redacted]");
    }

    static synchronized Trace openTrace() {
        if (directory == null) return null;
        try {
            if (!directory.isDirectory() && !directory.mkdirs()) return null;
            prune(MAX_FILES - 1);
            return new Trace(File.createTempFile("trace-", ".jsonl", directory));
        } catch (IOException | RuntimeException ignored) {
            LOG.warning("caption trace unavailable");
            return null;
        }
    }

    // 只从工作线程写入；一次播放一份，逐批落盘，异常退出不丢前面的记录。
    static final class Trace {
        private final File file;

        Trace(File file) { this.file = file; }

        private synchronized void append(JSONObject event, TranslationSettings settings) {
            try {
                if (file.length() >= 8 * 1024 * 1024) return;
                event.put("timeMs", System.currentTimeMillis());
                byte[] row = (redact(event.toString(), settings.apiKey) + "\n").getBytes(StandardCharsets.UTF_8);
                try (FileOutputStream out = new FileOutputStream(file, true)) {
                    out.write(row);
                }
            } catch (JSONException | IOException | RuntimeException ignored) {
                LOG.warning("caption trace write failed");
            }
        }

        void source(TranslationSettings settings, List<CaptionCue> cues) {
            try {
                JSONArray rows = new JSONArray();
                for (CaptionCue cue : cues) rows.put(new JSONArray().put(cue.startMs).put(cue.endMs).put(cue.text));
                append(new JSONObject().put("stage", "source").put("columns", "startMs,endMs,source")
                        .put("cues", rows), settings);
            } catch (JSONException | RuntimeException ignored) {
                LOG.warning("caption trace source snapshot failed");
            }
        }

        void cache(TranslationSettings settings, List<CaptionCue> cues, String[] drafts, CaptionReview.Group[] proofs) {
            try {
                JSONArray rows = new JSONArray();
                for (int i = 0; i < cues.size(); i++) {
                    CaptionCue c = cues.get(i);
                    CaptionReview.Group group = proofs[i];
                    rows.put(new JSONArray().put(i).put(c.startMs).put(c.endMs).put(c.text).put(drafts[i])
                            .put(group == null ? null : new JSONArray().put(group.first).put(group.last).put(group.text)));
                }
                append(new JSONObject().put("stage", "cache").put("model", settings.model)
                        .put("provider", settings.provider == null ? "compatible" : settings.provider.name())
                        .put("language", settings.targetLanguage).put("columns", "id,startMs,endMs,source,draft,proof")
                        .put("cues", rows), settings);
            } catch (JSONException | RuntimeException ignored) {
                LOG.warning("caption trace cache snapshot failed");
            }
        }

        // Only a deliberately enabled, short-lived video trace contains text.
        // A proposal can differ from the committed result or be discarded in full.
        void decision(TranslationSettings settings, CaptionPatch.Result result, boolean cacheHit,
                      boolean saved, String error) {
            try {
                boolean committed=result!=null && error.isEmpty();
                JSONObject event=new JSONObject().put("stage","decision").put("committed",committed)
                        .put("cacheHit",cacheHit).put("stored",committed && saved).put("error",error);
                if (committed) event.put("delta",new JSONObject(result.document));
                append(event,settings);
            } catch (JSONException | RuntimeException ignored) {
                LOG.warning("caption decision snapshot failed");
            }
        }

        void batch(TranslationSettings settings, String stage, Exchange exchange, BitSet missing,
                   String error, long elapsedMs, long retryMs) {
            try {
                JSONArray absent = new JSONArray();
                for (int i = missing.nextSetBit(0); i >= 0; i = missing.nextSetBit(i + 1)) absent.put(i);
                append(new JSONObject().put("stage", stage).put("startedMs", exchange.started)
                        .put("request", exchange.request).put("response", exchange.response.toString())
                        .put("usage", exchange.usage).put("truncated", exchange.truncated).put("http", exchange.http).put("error", error)
                        .put("elapsedMs", elapsedMs).put("retryMs", retryMs).put("missing", absent)
                        .put("columns", "id,attempt,elapsedMs,reply,validation,accepted").put("rows", exchange.rows), settings);
            } catch (JSONException | RuntimeException ignored) {
                LOG.warning("caption trace batch failed");
            }
        }
    }

    static final class Exchange {
        final long started = System.currentTimeMillis();
        final JSONArray rows = new JSONArray();
        final StringBuilder response = new StringBuilder();
        int http;
        JSONObject usage;
        String retryReason="";

        // Only numeric counters from the optional, video-specific trace. Never persist headers or URLs.
        void recordUsage(JSONObject event) throws JSONException {
            JSONObject src = event.optJSONObject("usage");
            if (src == null) src = event.optJSONObject("usageMetadata");
            if (src == null) return;
            if (usage == null) usage = new JSONObject();
            for (String key : new String[]{"prompt_tokens", "completion_tokens", "total_tokens", "reasoning_tokens",
                    "promptTokenCount", "candidatesTokenCount", "cachedContentTokenCount", "totalTokenCount", "thoughtsTokenCount"})
                if (src.opt(key) instanceof Number) usage.put(key, src.getLong(key));
            JSONObject output = src.optJSONObject("completion_tokens_details");
            if (output != null && output.opt("reasoning_tokens") instanceof Number)
                usage.put("reasoning_tokens", output.getLong("reasoning_tokens"));
            JSONObject details = src.optJSONObject("prompt_tokens_details");
            if (details != null && details.opt("cached_tokens") instanceof Number)
                usage.put("prompt_tokens_details", new JSONObject().put("cached_tokens", details.getLong("cached_tokens")));
        }
        String request;
        boolean truncated;

        void receive(String content) {
            int keep = Math.min(content.length(), 128 * 1024 - response.length());
            response.append(content, 0, keep);
            if (keep < content.length()) truncated = true;
        }

        void row(int id, int attempt, String reply, String reason, String accepted) {
            rows.put(new JSONArray().put(id).put(attempt).put(System.currentTimeMillis() - started)
                    .put(reply).put(reason).put(accepted));
        }
    }

    static synchronized void write(TranslationSettings s, int expected, int received, int status, long elapsed,
                                   String reason) {
        if (directory == null) return;
        File temp = null;
        try {
            if (!directory.isDirectory() && !directory.mkdirs()) throw new java.io.IOException();
            prune(MAX_FILES - 1);
            String id = UUID.randomUUID().toString().substring(0, 10);
            long time = System.currentTimeMillis();
            JSONObject issue = new JSONObject().put("timeMs", time).put("id", id)
                    .put("stage", "stream").put("model", redact(s.model, s.apiKey))
                    .put("provider", s.provider == null ? "compatible" : s.provider.name())
                    .put("expectedCount", expected).put("receivedCount", received)
                    .put("reason", reason).put("httpStatus", status).put("elapsedMs", elapsed);
            temp = File.createTempFile("partial-", ".tmp", directory);
            try (FileOutputStream out = new FileOutputStream(temp)) {
                out.write(issue.toString(2).getBytes(StandardCharsets.UTF_8));
            }
            if (!temp.renameTo(new File(directory, "issue-" + time + "-" + id + ".json"))) throw new java.io.IOException();
            LOG.info("issue=" + id + " reason=" + reason);
        } catch (Exception ignored) {
            LOG.warning("caption issue write failed");
        } finally {
            if (temp != null) temp.delete();
        }
    }
}
