package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.charset.StandardCharsets;
import java.security.cert.Certificate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicInteger;
import javax.net.ssl.HttpsURLConnection;

/** Standalone JVM checks using the Android org.json implementation and an in-process HTTPS fixture. */
public final class CaptionTranslatorChecks {
    private static final AtomicInteger requests = new AtomicInteger();
    private static volatile Fixture blocked;
    private static volatile boolean holdNext;
    private static volatile int status = 200;

    private static final class Fixture extends HttpsURLConnection {
        final ByteArrayOutputStream sent = new ByteArrayOutputStream();
        final CountDownLatch released = new CountDownLatch(1);
        Fixture(URL url) { super(url); }
        @Override public void connect() {}
        @Override public void disconnect() { released.countDown(); }
        @Override public boolean usingProxy() { return false; }
        @Override public String getCipherSuite() { return ""; }
        @Override public Certificate[] getLocalCertificates() { return null; }
        @Override public Certificate[] getServerCertificates() { return null; }
        @Override public OutputStream getOutputStream() { return sent; }
        @Override public String getHeaderField(String name) { return "Retry-After".equals(name) ? "30" : null; }
        @Override public int getResponseCode() throws IOException {
            requests.incrementAndGet();
            if (holdNext) {
                holdNext = false;
                blocked = this;
                try {
                    if (!released.await(3, TimeUnit.SECONDS)) throw new IOException("unreleased request");
                } catch (InterruptedException e) { throw new IOException(e); }
                throw new IOException("cancelled request");
            }
            return status;
        }
        @Override public InputStream getInputStream() throws IOException {
            try {
                JSONObject body = new JSONObject(sent.toString("UTF-8"));
                String input = body.getJSONArray("messages").getJSONObject(1).getString("content");
                JSONArray cues = new JSONObject(input).getJSONArray("cues");
                JSONArray reversed = new JSONArray();
                for (int i = cues.length() - 1; i >= 0; i--) {
                    JSONObject cue = cues.getJSONObject(i);
                    reversed.put(cue.put("text", "译 " + cue.getString("text")));
                }
                JSONObject message = new JSONObject().put("content", new JSONObject().put("cues", reversed).toString());
                String reply = new JSONObject().put("choices",
                        new JSONArray().put(new JSONObject().put("message", message))).toString();
                return new ByteArrayInputStream(reply.getBytes(StandardCharsets.UTF_8));
            } catch (Exception e) { throw new IOException(e); }
        }
    }

    private static void require(boolean condition, String message) {
        if (!condition) throw new AssertionError(message);
    }

    private interface Until { boolean ready(CaptionTranslator.Frame frame); }

    private static CaptionTranslator.Frame waitFor(CaptionTranslator t, long ms, Until until) throws Exception {
        long expires = System.nanoTime() + TimeUnit.SECONDS.toNanos(4);
        while (System.nanoTime() < expires) {
            CaptionTranslator.Frame frame = t.update(ms);
            if (until.ready(frame)) return frame;
            Thread.sleep(5);
        }
        throw new AssertionError("Timed out at " + ms + "ms: " + t.update(ms).status);
    }

    private static void requireRejectedBatch(String cues, int expected) throws Exception {
        JSONObject message = new JSONObject().put("content", "{\"cues\":" + cues + "}");
        String response = new JSONObject().put("choices", new JSONArray().put(
                new JSONObject().put("message", message))).toString();
        try {
            TranslationService.decodeBatch(response, expected);
            throw new AssertionError("Invalid translation mapping accepted");
        } catch (IOException rejected) { }
    }

    public static void main(String[] args) throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> !"https".equals(protocol) ? null : new URLStreamHandler() {
            @Override protected URLConnection openConnection(URL url) { return new Fixture(url); }
        });
        File cache = new File(args[0], "caption-check-" + UUID.randomUUID());
        TranslationSettings settings = new TranslationSettings("https://example.test/v1", "test-key", "test-model",
                "简体中文", TranslationSettings.BILINGUAL);
        requireRejectedBatch("[{\"id\":0,\"text\":\"A\"},{\"id\":0,\"text\":\"B\"}]", 2);
        requireRejectedBatch("[{\"id\":3,\"text\":\"C\"}]", 1);
        requireRejectedBatch("[{\"id\":0,\"text\":\" \"}]", 1);
        requireRejectedBatch("[{\"id\":0,\"text\":\"A\"}]", 2);
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            List<CaptionCue> overlap = Arrays.asList(new CaptionCue(2000, 3000, "B"), new CaptionCue(0, 5000, "A"));
            t.setTrack("video", "en", overlap, TranslationSettings.defaults());
            require(t.update(1500).source.equals("A"), "Sort unsorted cues");
            require(t.update(2000).source.equals("B"), "Latest cue on overlap");
            require(t.update(3000).source.equals("A"), "Resume remaining active cue");
            require(t.update(5000).source.isEmpty(), "End-exclusive subtitle interval");
            require(requests.get() == 0, "Unconfigured translation stays offline");

            List<CaptionCue> many = new ArrayList<>();
            for (int i = 0; i < 48; i++) many.add(new CaptionCue(2000L*i, 2000L*i+1200, "Line " + i));
            holdNext = true;
            t.setTrack("video", "en", many, settings);
            waitFor(t, 0, frame -> blocked != null);
            waitFor(t, 80000, frame -> frame.translation.equals("译 Line 40"));
            require(blocked.released.getCount() == 0, "Cancel obsolete request on seek");
            require(t.update(81200).source.isEmpty(), "No stale text during gap");
            waitFor(t, 80000, frame -> frame.translatedCount == 48);
            require(t.update(0).translation.equals("译 Line 0"), "Earlier cues covered after seeking ahead");
            int finished = requests.get();
            t.clear();
            require(t.update(0).source.isEmpty(), "Invalidate old track");
            t.setTrack("video", "en", many, settings);
            waitFor(t, 0, frame -> frame.translatedCount == 48);
            require(requests.get() == finished, "Resume from cache without calling the provider");

            // A shifted track with an inserted cue should resume entirely locally on the old portion.
            List<CaptionCue> revised = new ArrayList<>();
            revised.add(new CaptionCue(0, 180, "New introduction"));
            for (CaptionCue c : many) revised.add(new CaptionCue(c.startMs + 200, c.endMs + 220, c.text));
            t.setTrack("video", "en", revised, settings);
            waitFor(t, 80400, f -> f.translation.equals("译 Line 40"));
            require(t.update(400).translation.equals("译 Line 0"), "Backward seek uses the translated cue");
            for (int i = 0; i < 15; i++) t.update(410 + i);
            Thread.sleep(60);
            require(requests.get() == finished, "No unrelated prefetch on a cached replay");
            waitFor(t, 50, f -> f.translation.equals("译 New introduction"));
            require(requests.get() == finished + 1, "Fetch only the missing introduction");
            finished = requests.get();

            status = 429;
            t.setTrack("different-video", "en", many, settings);
            waitFor(t, 0, frame -> frame.status.contains("自动重试"));
            require(requests.get() == finished + 1, "Cache is isolated by video");
            require(t.update(0).source.equals("Line 0") && t.update(0).translation.isEmpty(), "Fallback to English");
            for (int i = 0; i < 20; i++) t.update(i);
            require(requests.get() == finished + 1, "Rate-limited batch remains on cooldown");
            status = 200;
            t.setTrack("different-video", "en", many, settings);
            waitFor(t, 0, frame -> !frame.translation.isEmpty());
        }
        System.out.println("Caption clock, seek cancellation, whole-track translation, cache and failure checks passed.");
    }
}
