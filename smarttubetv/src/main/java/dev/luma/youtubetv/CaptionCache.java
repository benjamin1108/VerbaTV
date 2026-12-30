package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;

import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStreamReader;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Arrays;
import java.util.List;
import java.util.HashMap;
import java.util.Map;

/** Private, disposable translation journal. All disk access takes place on the translation worker. */
final class CaptionCache {
    private static final long FILE_LIMIT = 8 * 1024 * 1024;
    private static final long DIRECTORY_LIMIT = 32 * 1024 * 1024;
    private static final int TIME_BYTES = Long.SIZE / Byte.SIZE;
    private final File file, legacy;
    private final List<CaptionCue> cues;
    private final String[] keys;
    private int[] widths;

    private CaptionCache(File file, File legacy, List<CaptionCue> cues, String[] keys) {
        this.file = file;
        this.legacy = legacy;
        this.cues = cues;
        this.keys = keys;
    }

    private static String hex(byte[] hash) {
        StringBuilder name = new StringBuilder(hash.length * 2);
        for (byte b : hash) name.append(Character.forDigit((b >>> 4) & 15, 16))
                .append(Character.forDigit(b & 15, 16));
        return name.toString();
    }

    static CaptionCache open(File directory, String video, String track, TranslationSettings settings,
                             List<CaptionCue> cues) {
        try {
            MessageDigest hash = MessageDigest.getInstance("SHA-256");
            add(hash, settings.accountId);
            add(hash, video);
            add(hash, track);
            add(hash, settings.endpoint);
            add(hash, settings.model);
            add(hash, settings.targetLanguage);
            // One journal per account, video, source track and translation configuration.
            // A timestamp correction elsewhere in the video must not invalidate this line.
            MessageDigest identity = MessageDigest.getInstance("SHA-256");
            for (String s : new String[] {"lines-v2", settings.accountId, video, track, settings.endpoint,
                    settings.model, settings.targetLanguage}) add(identity, s);
            String journal = hex(identity.digest());
            String[] keys = new String[cues.size()];
            int index = 0;
            ByteBuffer times = ByteBuffer.allocate(TIME_BYTES * 2);
            for (CaptionCue cue : cues) {
                times.putLong(0, cue.startMs).putLong(TIME_BYTES, cue.endMs);
                hash.update(times.array());
                add(hash, cue.text);
                // 只让旧版多句和百分比译文失效，普通字幕仍能直接复用。
                if (CaptionPlan.needsRefresh(cue.text)) add(identity, "sentence-facts-v1");
                add(identity, cue.text.trim().replaceAll("\\s+", " "));
                keys[index++] = hex(identity.digest());
            }
            if (directory.isDirectory() || directory.mkdirs()) {
                File file = new File(directory, journal + ".cues");
                File legacy = new File(directory, hex(hash.digest()) + ".cues");
                prune(directory, file);
                return new CaptionCache(file, legacy, cues, keys);
            }
        } catch (NoSuchAlgorithmException | SecurityException ignored) {
            // In-memory translation remains available if the disk cache cannot be opened.
        }
        return new CaptionCache(null, null, cues, null);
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

    int width(int i) { return widths == null ? 1 : widths[i]; }

    String[] read(int count) {
        widths = new int[count];
        Arrays.fill(widths, 1);
        String[] saved = new String[count];
        if (file == null) return saved;
        readFile(legacy, saved, null);
        Map<String, List<Integer>> lookup = new HashMap<>();
        for (int i = 0; i < keys.length; i++) {
            List<Integer> positions = lookup.get(keys[i]);
            if (positions == null) lookup.put(keys[i], positions = new java.util.ArrayList<>());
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
                    Object value = row.get(lookup == null ? 1 : 2);
                    if (!(value instanceof String)) continue;
                    String text = (String) value;
                    if (text.trim().isEmpty() || text.length() > TranslationService.MAX_CUE_CHARS * 3) continue;
                    if (lookup == null) {
                        int index = row.getInt(0);
                        if (index >= 0 && index < saved.length && !CaptionPlan.needsRefresh(cues.get(index).text))
                            saved[index] = text;
                    } else {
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
                        if (found < 0) continue;
                        JSONArray members = row.optJSONArray(3);
                        if (members == null) {
                            if (widths[found] == 1) saved[found] = text;
                        } else {
                            int n = members.length();
                            if (n < 2 || n > 3 || !CaptionText.canJoin(cues, found, found + n - 1)) continue;
                            boolean match = true;
                            for (int j = 0; j < n; j++) {
                                if (!keys[found+j].equals(members.optString(j)) || widths[found+j] != 1) match = false;
                            }
                            if (!match) continue;
                            for (int j = 0; j < n; j++) {
                                widths[found+j] = j == 0 ? n : 0;
                                saved[found+j] = text;
                            }
                        }
                    }
                } catch (JSONException ignored) {
                    // Power loss may leave one torn record. Other cues remain usable.
                }
            }
            file.setLastModified(System.currentTimeMillis());
        } catch (IOException ignored) {
            // Earlier decoded records are still usable.
        }
    }

    void append(List<Integer> indices, List<String> translated) {
        if (file == null) return;
        StringBuilder batch = new StringBuilder();
        for (int i = 0; i < indices.size(); i++) {
            // Leading newline isolates each record from any interrupted previous write.
            if (translated.get(i) == null) continue;
            int index = indices.get(i);
            int span = CaptionBatch.width(translated, i);
            if (span == 0) continue;
            JSONArray row = new JSONArray().put(keys[index]).put(cues.get(index).startMs).put(translated.get(i));
            if (span > 1) {
                JSONArray keysInGroup = new JSONArray();
                for (int j = 0; j < span; j++) keysInGroup.put(keys[indices.get(i+j)]);
                row.put(keysInGroup);
            }
            batch.append('\n').append(row);
        }
        if (batch.length() == 0) return;
        byte[] bytes = batch.toString().getBytes(StandardCharsets.UTF_8);
        if (file.length() + bytes.length > FILE_LIMIT) return;
        try (FileOutputStream output = new FileOutputStream(file, true)) {
            output.write(bytes);
        } catch (IOException ignored) {
            // The track already has the translated lines in memory.
        }
    }
}
