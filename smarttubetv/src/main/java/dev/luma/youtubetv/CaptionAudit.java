package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.File;
import java.io.FileOutputStream;
import java.nio.charset.StandardCharsets;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.logging.Logger;

/** Failure-only, app-scoped evidence. Never write headers, credentials, media URLs or account IDs. */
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
        File[] files = directory.listFiles((parent, name) -> name.startsWith("issue-") && name.endsWith(".json"));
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

    static synchronized void write(TranslationSettings s, boolean review, List<String> source, byte[] request,
                                   String response, int status, long elapsed, String reason, boolean truncated) {
        if (directory == null) return;
        File temp = null;
        try {
            if (!directory.isDirectory() && !directory.mkdirs()) throw new java.io.IOException();
            prune(MAX_FILES - 1);
            String id = UUID.randomUUID().toString().substring(0, 10);
            long time = System.currentTimeMillis();
            JSONArray sent = new JSONArray();
            for (String text : source) sent.put(redact(text, s.apiKey));
            JSONObject issue = new JSONObject().put("timeMs", time).put("id", id)
                    .put("stage", review ? "review" : "preview").put("model", redact(s.model, s.apiKey))
                    .put("provider", s.provider == null ? "compatible" : s.provider.name())
                    .put("expectedCount", source.size()).put("reason", reason).put("httpStatus", status)
                    .put("elapsedMs", elapsed).put("source", sent)
                    .put("requestBody", redact(new String(request, StandardCharsets.UTF_8), s.apiKey))
                    .put("responseBody", response == null ? JSONObject.NULL : redact(response, s.apiKey))
                    .put("responseTruncated", truncated);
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
