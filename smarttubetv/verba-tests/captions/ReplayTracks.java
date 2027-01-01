package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;

import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.security.MessageDigest;
import java.util.ArrayList;
import java.util.BitSet;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;

/** Run against an explicitly supplied, private corpus. This program has no network transport. */
public final class ReplayTracks {
    private static String digest(byte[] input) throws Exception {
        StringBuilder text = new StringBuilder();
        for (byte b : MessageDigest.getInstance("SHA-256").digest(input))
            text.append(String.format(Locale.US, "%02x", b & 255));
        return text.toString();
    }

    private static JSONArray cues(List<CaptionCue> cues) {
        JSONArray ids = new JSONArray();
        for (int i=0; i<cues.size(); i++) {
            CaptionCue x = cues.get(i);
            ids.put(new JSONArray().put(i).put(x.startMs).put(x.endMs).put(x.text)
                    .put(x.sourceFrom).put(x.sourceTo).put(x.estimated).put(x.breakBefore).put(x.speechEndMs));
        }
        return ids;
    }

    private static String compact(String text) {
        return CaptionText.speech(text).toLowerCase(Locale.ROOT).replaceAll("[^\\p{L}\\p{N}]+", "");
    }

    private static JSONObject replay(byte[] bytes, String kind) throws Exception {
        String source = new String(bytes, StandardCharsets.UTF_8);
        EnglishCaptions.Result raw = new EnglishCaptions.Result(EnglishCaptions.parse(source,
                "asr".equals(kind) || "asr-translated".equals(kind)),kind,"");
        EnglishCaptions.Result words = SpeechCues.anchors(raw);
        EnglishCaptions.Result prepared = CaptionRhythm.prepare(raw);
        BitSet available = new BitSet();
        StringBuilder wanted = new StringBuilder(), got = new StringBuilder();
        for (CaptionCue w : words.cues) {
            if (w.sourceFrom < 0) continue; // Keep the sound in raw, not on a speech screen.
            available.set(w.sourceFrom);
            wanted.append(w.text).append(' ');
        }
        int malformed = 0, tooShort = 0, duration = 0;
        long latest = -1;
        for (CaptionCue c : prepared.cues) {
            if (c.startMs < latest || c.startMs >= c.speechEndMs || c.speechEndMs > c.endMs ||
                    c.sourceFrom < 0 || c.sourceTo < c.sourceFrom || c.sourceTo >= raw.cues.size()) malformed++;
            if (c.endMs - c.startMs < 600) tooShort++;
            latest = c.startMs;
            duration += c.speechEndMs-c.startMs;
            got.append(c.text).append(' ');
        }
        JSONArray removed = new JSONArray();
        for (int i=0; i<raw.cues.size(); i++) {
            CaptionCue c = raw.cues.get(i);
            if (!available.get(i) && !compact(c.text).isEmpty()) removed.put(i);
        }
        JSONObject report = new JSONObject().put("raw",raw.cues.size()).put("units",prepared.cues.size())
                .put("rollups",prepared.removedRollups).put("ms",duration).put("short",tooShort)
                .put("malformed",malformed).put("speechPreserved",compact(wanted.toString()).equals(compact(got.toString())))
                .put("idsRemoved",removed).put("wordEvents", words.cues.size());
        return new JSONObject().put("stats",report).put("raw",cues(raw.cues)).put("anchors",cues(words.cues))
                .put("prepared",cues(prepared.cues));
    }

    public static void main(String[] args) throws Exception {
        Path manifest = Path.of(args[0]).toRealPath();
        Path output = Path.of(args[1]);
        Files.createDirectories(output);
        List<String> stats = new ArrayList<>();
        HashSet<String> videos = new HashSet<>();
        for (String line : Files.readAllLines(manifest)) {
            if (line.isEmpty()) continue;
            String[] row = line.split("\\t", -1);
            if (row.length<5 || !row[0].matches("(?:[a-zA-Z0-9_-]{11}|[a-f0-9]{32})") ||
                    !row[2].matches("asr|manual|translated|asr-translated|unknown")) throw new IllegalArgumentException("Invalid row");
            if (!videos.add(row[0])) throw new IllegalArgumentException("Duplicate video ID");
            Path f = manifest.getParent().resolve(row[1]).toRealPath();
            if (!f.startsWith(manifest.getParent()) || Files.size(f) > 8*1024*1024) throw new IllegalArgumentException("Path");
            byte[] bytes = Files.readAllBytes(f);
            if (!digest(bytes).equals(row[4])) throw new IllegalArgumentException("Unexpected input hash");
            // Ordinary translations retain their own source clocks. Only explicitly
            // verified ASR origins can enter the structural window decoder.
            JSONObject result = replay(bytes, row[2]);
            result.getJSONObject("stats").put("id",row[0]).put("kind",row[2]).put("hash",row[4]);
            Files.writeString(output.resolve(row[0]+".json"),result.toString());
            stats.add(result.getJSONObject("stats").toString());
        }
        Files.write(output.resolve("summary.jsonl"),stats);
        System.out.println("Processed "+stats.size()+" independent caption tracks");
    }
}
