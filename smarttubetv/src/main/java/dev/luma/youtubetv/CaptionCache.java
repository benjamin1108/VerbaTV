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
import java.util.ArrayList;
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
    private final boolean proof, linkedDraft;

    private CaptionCache(File file, List<CaptionCue> cues, MessageDigest digest, boolean proof, boolean linkedDraft) {
        this.linkedDraft = linkedDraft;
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
        boolean linkedDraft = !proof && settings.provider != null;
        try {
            // One journal per account, video, source track and translation configuration.
            // Drafts can follow minor clock corrections. Global reviews depend on the whole track.
            MessageDigest identity = MessageDigest.getInstance("SHA-256");
            String format = proof ? "global-groups-v2" : !linkedDraft ? "timed-draft-v2"
                    : cues.size() > DraftSequence.CHECKLIST_SIZE ? "context-draft-v5" : "context-draft-v4";
            for (String s : new String[] {format, settings.accountId, video, track, settings.endpoint,
                    settings.model, settings.targetLanguage}) add(identity, s);
            if (linkedDraft) {
                // Both prompt forms can contribute to one draft after a seek or retry.
                // Switching review on/off must not invalidate correctly translated rows.
                add(identity, CaptionPrompts.instructions(settings.targetLanguage,false,true));
                add(identity, CaptionPrompts.instructions(settings.targetLanguage,false,false));
                add(identity, CaptionPrompts.recovery(settings.targetLanguage));
                add(identity, CaptionPrompts.fragment(settings.targetLanguage));
            }
            if (proof) {
                for (CaptionCue cue : cues) {
                    add(identity, cue.text);
                    add(identity, cue.startMs + "/" + cue.speechEndMs + "/" + cue.breakBefore + "/" + cue.estimated);
                    if (cue.left != null) add(identity, cue.left.text + "/" + cue.right.startMs);
                }
            }
            String journal = hex(identity.digest());
            if (directory.isDirectory() || directory.mkdirs()) {
                File file = new File(directory, journal + ".cues");
                prune(directory, file);
                return new CaptionCache(file, cues, identity, proof, linkedDraft);
            }
        } catch (NoSuchAlgorithmException | SecurityException ignored) {
            // In-memory translation remains available if the disk cache cannot be opened.
        }
        return new CaptionCache(null, cues, null, proof, linkedDraft);
    }

    private String key(int i) {
        if (keys[i] == null) {
            if (linkedDraft) {
                // Same words and timestamps can belong to different speakers. Include
                // the stable source position and its neighbors, without binding clock jitter.
                add(digest, Integer.toString(i));
                for (int j = Math.max(0,i-1); j <= Math.min(i+1,cues.size()-1); j++) {
                    CaptionCue context = cues.get(j);
                    add(digest, context.breakBefore ? "boundary" : "continuation");
                    add(digest, context.text);
                }
            } else add(digest, SPACES.matcher(cues.get(i).text.trim()).replaceAll(" "));
            keys[i] = hex(digest.digest());
        }
        return keys[i];
    }

    private String groupKey(int first, int last, String[] drafts) {
        add(digest, first + "/" + last);
        for (int i = first; i <= last; i++) add(digest, drafts[i]);
        return hex(digest.digest());
    }

    // A group is one journal record. A torn tail or a changed draft invalidates the entire group.
    List<CaptionReview.Group> readProofs(String[] drafts) {
        List<CaptionReview.Group> result = new ArrayList<>();
        if (!proof || file == null || !file.isFile() || file.length() > FILE_LIMIT) return result;
        try (BufferedReader reader = new BufferedReader(new InputStreamReader(
                new FileInputStream(file), StandardCharsets.UTF_8))) {
            String line;
            while ((line = reader.readLine()) != null) {
                if (line.isEmpty()) continue;
                try {
                    JSONArray row = new JSONArray(line);
                    if (row.length() != 5 || !(row.get(0) instanceof Integer) || !(row.get(1) instanceof Integer)
                            || !(row.get(2) instanceof String)) continue;
                    int first = row.getInt(0), last = row.getInt(1);
                    if (first < 0 || last < first || last >= cues.size() || last - first >= CaptionTranslator.REVIEW_BATCH)
                        continue;
                    String text = row.getString(2);
                    if (text.isEmpty() || text.equals("=") || text.length() > TranslationService.MAX_CUE_CHARS * 3
                            || !groupKey(first, last, drafts).equals(row.getString(3))) continue;
                    result.add(new CaptionReview.Group(first, last, text, row.getBoolean(4)));
                } catch (JSONException ignored) {
                    // Preserve preceding records when a write is interrupted.
                }
            }
            file.setLastModified(System.currentTimeMillis());
        } catch (IOException ignored) { }
        return result;
    }

    synchronized boolean appendProof(CaptionReview.Group group, String[] drafts) {
        return proof && file != null && write(new JSONArray().put(group.first).put(group.last)
                .put(group.text).put(groupKey(group.first, group.last, drafts)).put(group.local));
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

    static void prune(File directory, File current) {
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
        String[] saved = new String[keys.length];
        if (proof || file == null || !file.isFile()) return saved;
        Map<String, List<Integer>> lookup = new HashMap<>();
        for (int i = 0; i < keys.length; i++) {
            String key = key(i);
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
                    if (text.length() > TranslationService.MAX_CUE_CHARS * 3 || !CaptionText.hasTranslation(text)) continue;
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

    synchronized boolean append(int index, String translated) {
        return !proof && file != null && CaptionText.hasTranslation(translated)
                && write(new JSONArray().put(key(index)).put(cues.get(index).startMs).put(translated));
    }

    private boolean write(JSONArray row) {
        try {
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
