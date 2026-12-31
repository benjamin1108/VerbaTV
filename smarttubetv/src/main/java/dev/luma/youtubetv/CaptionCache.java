package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Arrays;
import java.util.List;
import java.util.HashMap;
import java.util.Map;
import java.util.regex.Pattern;

/** Private, disposable translation journal. All disk access takes place on the translation worker. */
final class CaptionCache {
    private static final long FILE_LIMIT = 8 * 1024 * 1024;
    private static final long DIRECTORY_LIMIT = 32 * 1024 * 1024;
    private static final Pattern SPACES = Pattern.compile("\\s+");
    private final File file;
    private final List<CaptionCue> cues;
    private final String[] keys;
    private final MessageDigest digest;
    private final boolean proof;

    private CaptionCache(File file, List<CaptionCue> cues, MessageDigest digest, boolean proof) {
        this.file = file;
        this.cues = cues;
        this.keys = new String[cues.size()];
        this.digest = digest;
        this.proof = proof;
    }

    private static String hex(byte[] hash) {
        StringBuilder name = new StringBuilder(hash.length * 2);
        for (byte b : hash) name.append(Character.forDigit((b >>> 4) & 15, 16))
                .append(Character.forDigit(b & 15, 16));
        return name.toString();
    }

    static CaptionCache open(File directory, String video, String track, TranslationSettings settings,
                             List<CaptionCue> cues) {
        return open(directory, video, track, settings, cues, false);
    }

    static CaptionCache open(File directory, String video, String track, TranslationSettings settings,
                             List<CaptionCue> cues, boolean proof) {
        try {
            // One journal per account, video, source track and translation configuration.
            // A timestamp correction elsewhere in the video must not invalidate this line.
            MessageDigest identity = MessageDigest.getInstance("SHA-256");
            for (String s : new String[] {proof ? "rhythm-review-v1" : "full-context-v1", settings.accountId, video, track, settings.endpoint,
                    settings.model, settings.targetLanguage}) add(identity, s);
            String journal = hex(identity.digest());
            if (directory.isDirectory() || directory.mkdirs()) {
                File file = new File(directory, journal + ".cues");
                prune(directory, file);
                return new CaptionCache(file, cues, identity, proof);
            }
        } catch (NoSuchAlgorithmException | SecurityException ignored) {
            // In-memory translation remains available if the disk cache cannot be opened.
        }
        return new CaptionCache(null, cues, null, proof);
    }

    // 冷启动没有日志时免去全片哈希；部分命中只索引已有初稿的精校记录。
    private String key(int i, String draft) {
        if (keys[i] == null) {
            CaptionCue cue = cues.get(i);
            add(digest, SPACES.matcher(cue.text.trim()).replaceAll(" "));
            if (proof) {
                add(digest, draft);
                add(digest, String.valueOf(cue.endMs - cue.startMs));
                add(digest, cue.left == null ? "" : cue.left.text);
                for (int j = i-2; j <= i+2; j++) {
                    add(digest, j < 0 || j >= cues.size() ? "" : cues.get(j).text);
                }
            }
            keys[i] = hex(digest.digest());
        }
        return keys[i];
    }

    private static void add(MessageDigest hash, String value) {
        byte[] bytes = (value == null ? "" : value).getBytes(StandardCharsets.UTF_8);
        int length = bytes.length;
        hash.update((byte) (length >>> 24));
        hash.update((byte) (length >>> 16));
        hash.update((byte) (length >>> 8));
        hash.update((byte) length);
        hash.update(bytes);
    }

    private static void prune(File directory, File current) {
        File[] files = directory.listFiles((parent, name) -> name.endsWith(".cues"));
        if (files == null) return;
        long total = 0;
        for (File f : files) total += f.length();
        if (total <= DIRECTORY_LIMIT - FILE_LIMIT) return;
        Arrays.sort(files, (a, b) -> Long.compare(a.lastModified(), b.lastModified()));
        for (File f : files) {
            if (current.equals(f)) continue;
            long length = f.length();
            if (f.delete()) total -= length;
            if (total <= DIRECTORY_LIMIT - FILE_LIMIT) break;
        }
    }

    String[] read(int count) { return read(null); }

    String[] read(String[] drafts) {
        String[] saved = new String[keys.length];
        if (file == null || !file.isFile()) return saved;
        Map<String, List<Integer>> lookup = new HashMap<>();
        for (int i = 0; i < keys.length; i++) {
            if (proof && drafts[i] == null) continue;
            String key = key(i, proof ? drafts[i] : null);
            List<Integer> positions = lookup.get(key);
            if (positions == null) lookup.put(key, positions = new java.util.ArrayList<>());
            positions.add(i);
        }
        readFile(file, saved, lookup);
        return saved;
    }

    private void readFile(File file, String[] saved, Map<String, List<Integer>> lookup) {
        if (file == null || !file.isFile() || file.length() > FILE_LIMIT) return;
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                new FileInputStream(file), StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.isEmpty()) continue;
                try {
                    JSONArray row = new JSONArray(line);
                    Object value = row.get(2);
                    if (!(value instanceof String)) continue;
                    String text = (String) value;
                    if (text.trim().isEmpty() || text.length() > TranslationService.MAX_CUE_CHARS * 3) continue;
                    List<Integer> positions = lookup.get(row.getString(0));
                    if (positions == null) continue;
                    long start = row.getLong(1);
                    if (start < 0) continue;
                    // Match the nearest occurrence, not every repetition of the same phrase.
                    int lo = 0, hi = positions.size();
                    while (lo < hi) {
                        int mid = (lo + hi) >>> 1;
                        if (cues.get(positions.get(mid)).startMs < start) lo = mid + 1;
                        else hi = mid;
                    }
                    long best = 1201;
                    int found = -1;
                    for (int pos = Math.max(0, lo - 1); pos <= Math.min(lo, positions.size() - 1); pos++) {
                        int i = positions.get(pos);
                        long delta = Math.abs(cues.get(i).startMs - start);
                        if (delta < best) { best = delta; found = i; }
                    }
                    if (found >= 0) saved[found] = text;
                } catch (JSONException ignored) {
                    // Power loss may leave one torn record. Other cues remain usable.
                }
            }
            file.setLastModified(System.currentTimeMillis());
        } catch (IOException ignored) {
            // Earlier decoded records are still usable.
        }
    }

    boolean append(int index, String translated) { return append(index, translated, null); }

    synchronized boolean append(int index, String translated, String draft) {
        if (file == null) return false;
        try {
            JSONArray row = new JSONArray().put(key(index, draft)).put(cues.get(index).startMs).put(translated);
            byte[] bytes = ("\n" + row).getBytes(StandardCharsets.UTF_8);
            if (file.length() + bytes.length > FILE_LIMIT) return false;
            try (FileOutputStream output = new FileOutputStream(file, true)) {
                output.write(bytes);
            }
            return true;
        } catch (IOException | SecurityException ignored) {
            // The track already has the translated lines in memory.
            return false;
        }
    }
}
