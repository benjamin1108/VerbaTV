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

/** Private, disposable translation journal. All disk access takes place on the translation worker. */
final class CaptionCache {
    private static final long FILE_LIMIT = 8 * 1024 * 1024;
    private static final long DIRECTORY_LIMIT = 32 * 1024 * 1024;
    private static final int TIME_BYTES = Long.SIZE / Byte.SIZE;
    private final File file;

    private CaptionCache(File file) { this.file = file; }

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
            ByteBuffer times = ByteBuffer.allocate(TIME_BYTES * 2);
            for (CaptionCue cue : cues) {
                times.putLong(0, cue.startMs).putLong(TIME_BYTES, cue.endMs);
                hash.update(times.array());
                add(hash, cue.text);
            }
            StringBuilder name = new StringBuilder();
            for (byte b : hash.digest()) {
                name.append(Character.forDigit((b >>> 4) & 15, 16));
                name.append(Character.forDigit(b & 15, 16));
            }
            if (directory.isDirectory() || directory.mkdirs()) {
                File file = new File(directory, name + ".cues");
                prune(directory, file);
                return new CaptionCache(file);
            }
        } catch (NoSuchAlgorithmException | SecurityException ignored) {
            // In-memory translation remains available if the disk cache cannot be opened.
        }
        return new CaptionCache(null);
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

    String[] read(int count) {
        String[] saved = new String[count];
        if (file == null || !file.isFile() || file.length() > FILE_LIMIT) return saved;
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                new FileInputStream(file), StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.isEmpty()) continue;
                try {
                    JSONArray row = new JSONArray(line);
                    int index = row.getInt(0);
                    Object value = row.get(1);
                    if (index >= 0 && index < count && value instanceof String) {
                        String text = (String) value;
                        if (!text.isEmpty() && text.length() <= TranslationService.MAX_CUE_CHARS * 3) {
                            saved[index] = text;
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
        return saved;
    }

    void append(List<Integer> indices, List<String> translated) {
        if (file == null) return;
        StringBuilder batch = new StringBuilder();
        for (int i = 0; i < indices.size(); i++) {
            // Leading newline isolates each record from any interrupted previous write.
            batch.append('\n').append(new JSONArray().put(indices.get(i)).put(translated.get(i)));
        }
        byte[] bytes = batch.toString().getBytes(StandardCharsets.UTF_8);
        if (file.length() + bytes.length > FILE_LIMIT) return;
        try (FileOutputStream output = new FileOutputStream(file, true)) {
            output.write(bytes);
        } catch (IOException ignored) {
            // The track already has the translated lines in memory.
        }
    }
}
