package dev.luma.youtubetv;

import org.json.JSONArray;
import java.io.File;
import java.io.FileInputStream;
import java.io.FileOutputStream;
import java.io.IOException;
import java.nio.charset.StandardCharsets;

/** One validated delta per immutable track. An empty edit list is a successful review. */
final class CaptionPatchStore {
    private final CaptionPatch plan;
    private final File file;

    CaptionPatchStore(File directory, String video, String track, TranslationSettings settings, CaptionPatch plan) {
        this.plan = plan;
        JSONArray key = new JSONArray().put("caption-delta-v4").put(CaptionChoices.POLICY)
                .put(CaptionLinks.CONFIRM).put(settings.accountId).put(video).put(track)
                .put(settings.endpoint).put(settings.model).put(settings.targetLanguage).put(plan.identity);
        file = new File(directory, CaptionPatch.digest(key.toString()) + ".cues");
    }

    CaptionPatch.Result load() {
        try {
            long size = file.length();
            if (size < 66 || size > CaptionPatch.MAX_OUTPUT * 4L + 65) return null;
            byte[] bytes = new byte[(int)size];
            try (FileInputStream stream = new FileInputStream(file)) {
                for (int offset = 0; offset < size;) {
                    int n = stream.read(bytes, offset, bytes.length-offset);
                    if (n <= 0) return null;
                    offset += n;
                }
                if (stream.read() != -1) return null;
            }
            String wire = new String(bytes, StandardCharsets.UTF_8);
            if (wire.length() <= 65 || wire.charAt(64) != '\n') return null;
            String doc = wire.substring(65);
            if (!wire.substring(0,64).equals(CaptionPatch.digest(doc))) return null;
            CaptionPatch.Result result = plan.validate(doc);
            file.setLastModified(System.currentTimeMillis());
            return result;
        } catch (IOException | SecurityException malformed) { return null; }
    }

    boolean save(CaptionPatch.Result result) {
        File temp = null;
        try {
            File dir = file.getParentFile();
            if (dir == null || (!dir.isDirectory() && !dir.mkdirs())) return false;
            CaptionCache.prune(dir,file);
            String data = result.document;
            temp = File.createTempFile("caption-review-", ".part", dir);
            try (FileOutputStream out = new FileOutputStream(temp)) {
                out.write((CaptionPatch.digest(data) + "\n" + data).getBytes(StandardCharsets.UTF_8));
                out.getFD().sync();
            }
            return temp.renameTo(file);
        } catch (IOException | SecurityException ignored) {
            return false;
        } finally {
            if (temp != null) temp.delete();
        }
    }
}
