package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;

public final class EnglishCaptionChecks {
    private static final String BASE = "https://www.youtube.com/api/timedtext?";
    private static final String JSON = "{\"events\":[{\"id\":1,\"tStartMs\":0},"
            + "{\"tStartMs\":1200,\"dDurationMs\":5300,\"segs\":[{\"utf8\":\"Hello\"},{\"utf8\":\" &amp; bye\"}]},"
            + "{\"tStartMs\":1900,\"aAppend\":1,\"segs\":[{\"utf8\":\"\\n\"}]},"
            + "{\"tStartMs\":2500,\"aAppend\":1,\"segs\":[{\"utf8\":\"again\"}]}]}";

    private static void require(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }
    private static JSONObject track(String lang, String vss, String query) throws Exception {
        return new JSONObject().put("languageCode", lang).put("vssId", vss).put("baseUrl", BASE + query);
    }
    private static JSONObject response(JSONObject... tracks) throws Exception {
        JSONArray array = new JSONArray();
        for (JSONObject track : tracks) array.put(track);
        return new JSONObject().put("captions", new JSONObject().put("playerCaptionsTracklistRenderer",
                new JSONObject().put("captionTracks", array)));
    }
    private static void line(CaptionCue cue, long start, long end, String text) {
        require(cue.startMs == start && cue.endMs == end && cue.text.equals(text), "Unexpected cue: " + cue.text);
    }
    public static void main(String[] args) throws Exception {
        List<CaptionCue> ttml = EnglishCaptions.parse("<tt xmlns=\"http://www.w3.org/ns/ttml\"><body><div>"
                + "<p begin=\"00:01:02.120\" end=\"00:01:04.25\"><span>First</span><br/>Second</p>"
                + "<p begin=\"65.5s\" dur=\"1600ms\">Third</p></div></body></tt>", false);
        line(ttml.get(0), 62120, 64250, "First\nSecond");
        line(ttml.get(1), 65500, 67100, "Third");
        JSONObject generated = track("en", "a.en", "lang=en&id=asr");
        JSONObject human = track("en-GB", ".en-GB", "lang=en-GB&id=manual");
        JSONObject foreign = track("fr", ".fr", "lang=fr");
        JSONObject translated = track("en", ".en", "lang=es&tl%61ng=en");
        JSONObject fake = track("en", ".en", "lang=en").put("baseUrl", "https://youtube.com.example/api/timedtext");
        JSONObject inputs = response(generated, translated, foreign, human);
        List<String> calls = new ArrayList<>();
        EnglishCaptions.Result manual = EnglishCaptions.load(inputs, url -> { calls.add(url); return JSON; });
        require(manual.kind.equals("manual") && calls.size() == 1 && calls.get(0).endsWith("id=manual&fmt=json3"),
                "Regional human English takes priority");
        line(manual.cues.get(0), 1200, 6500, "Hello & bye");
        calls.clear();
        EnglishCaptions.Result asr = EnglishCaptions.load(inputs, url -> {
            calls.add(url);
            if (url.contains("id=manual")) throw new IOException("HTTP 403");
            return JSON;
        });
        require(asr.kind.equals("asr") && asr.error.contains("人工") && calls.size() == 2, "ASR fallback after one failure");
        require(asr.cues.size() == 2, "Skip empty ASR append events");
        line(asr.cues.get(0), 1200, 2500, "Hello & bye");
        line(asr.cues.get(1), 2500, 6500, "again");
        EnglishCaptions.Result absent = EnglishCaptions.load(response(translated, foreign), url -> {
            throw new AssertionError("Unexpected foreign or machine-translated track");
        });
        require(absent.cues.isEmpty() && absent.error.isEmpty(), "No original English differs from failure");
        EnglishCaptions.Result rejected = EnglishCaptions.load(response(fake), url -> { throw new AssertionError(url); });
        require(rejected.cues.isEmpty() && !rejected.error.isEmpty(), "Unexpected caption origin rejected");
        String xml = "<?xml version=\"1.0\"?><timedtext><body><p t=\"0\" d=\"2000\"><s>Hello</s>"
                + "<s> friends!</s><br/>A &amp; B</p><p t=\"2000\">next</p><p t=\"3000\">last</p></body></timedtext>";
        List<CaptionCue> srv = EnglishCaptions.parse(xml, false);
        line(srv.get(0), 0, 2000, "Hello friends!\nA & B");
        line(srv.get(1), 2000, 3000, "next");
        line(EnglishCaptions.parse("<transcript><text start=\"1.123\" dur=\"2.5\">Tom&amp;#39;s</text></transcript>",
                false).get(0), 1123, 3623, "Tom's");
        List<CaptionCue> vtt = EnglishCaptions.parse("WEBVTT\n\n00:00.000 --> 00:02.000\n<i>first</i>\n\n"
                + "00:01.900 --> 00:00:04.050 align:start\nfirst\n<00:02.000>second\n", true);
        line(vtt.get(0), 0, 1900, "first");
        line(vtt.get(1), 1900, 4050, "second");
        try {
            EnglishCaptions.parse("<!DOCTYPE transcript><transcript/>", true);
            throw new AssertionError("Unexpected DTD processing");
        } catch (IOException expected) { }
        System.out.println("English source selection, fallback, JSON3, srv3, legacy XML and WebVTT checks passed.");
    }
}
