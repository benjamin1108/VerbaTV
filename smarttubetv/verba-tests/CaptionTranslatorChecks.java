package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.BufferedReader;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.io.SequenceInputStream;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.charset.StandardCharsets;
import java.security.cert.Certificate;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.UUID;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import javax.net.ssl.HttpsURLConnection;

/** 同一套 HTTPS 替身在桌面 JVM 和电视 app_process 执行，不访问真实服务。 */
public final class CaptionTranslatorChecks {
    private static final TranslationSettings SETTINGS = new TranslationSettings("https://example.test/v1",
            "fixture-key", "test-model", "简体中文", TranslationSettings.BILINGUAL);
    private static final List<Fixture> calls = new CopyOnWriteArrayList<>();
    private static final List<Fixture> reviews = new CopyOnWriteArrayList<>();
    private static volatile int status = 200;
    private static volatile boolean block, truncate, rejectOne, rejectEight;
    private static File cache;

    private static final class Fixture extends HttpsURLConnection {
        final ByteArrayOutputStream sent = new ByteArrayOutputStream();
        final CountDownLatch release = new CountDownLatch(1);
        final CountDownLatch finished = new CountDownLatch(1);
        final long started = System.nanoTime();
        String input, target;
        boolean review;

        Fixture(URL url) { super(url); }
        public void connect() {}
        public void disconnect() { release.countDown(); finished.countDown(); }
        public boolean usingProxy() { return false; }
        public String getCipherSuite() { return ""; }
        public Certificate[] getLocalCertificates() { return null; }
        public Certificate[] getServerCertificates() { return null; }
        public OutputStream getOutputStream() { return sent; }
        public String getHeaderField(String name) { return "Retry-After".equals(name) ? "30" : null; }
        public int getResponseCode() throws IOException {
            try {
                JSONObject body = new JSONObject(sent.toString("UTF-8"));
                input = body.getJSONArray("messages").getJSONObject(1).getString("content");
                target = input.substring(input.lastIndexOf(':') + 1).trim();
                review = input.contains("Review ONLY these IDs");
                (review ? reviews : calls).add(this);
                return status;
            } catch (Exception e) { throw new IOException(e); }
        }
        public InputStream getInputStream() throws IOException {
            try {
                List<Integer> ids = new ArrayList<>();
                for (String range : target.split(" ")) {
                    String[] pair = range.split("-");
                    for (int i = Integer.parseInt(pair[0]); i <= Integer.parseInt(pair[pair.length - 1]); i++) ids.add(i);
                }
                int id = ids.get(0);
                if (review) {
                    JSONArray rows = new JSONArray();
                    for (int i : ids) rows.put(new JSONArray().put(i).put(rejectEight && i < 8 ? "错误" : i == 0 ? "="
                            : rejectOne && i == 1 ? "数字丢失" : "精校" + i));
                    return bytes(delta(new JSONObject().put("cues", rows).toString()) + "data: [DONE]\n\n");
                }
                String prefix = delta("{\"cues\":[[" + id + ",\"译") + delta(id + "\"]");
                if (truncate) return bytes(prefix + delta(",[1,\"半条") + "data: [DONE]\n\n");
                StringBuilder rest = new StringBuilder();
                for (int i = 1; i < ids.size(); i++) {
                    rest.append(',').append(new JSONArray().put(ids.get(i)).put("译" + ids.get(i)));
                }
                InputStream second = bytes(delta(rest + "]}") + "data: [DONE]\n\n");
                if (!block) release.countDown();
                return new SequenceInputStream(bytes(prefix), new InputStream() {
                    public int read() throws IOException {
                        try {
                            if (!release.await(25, TimeUnit.SECONDS)) throw new IOException("timed out");
                        } catch (InterruptedException e) { throw new IOException(e); }
                        return second.read();
                    }
                });
            } catch (Exception e) { throw new IOException(e); }
        }
    }

    private static String delta(String text) throws Exception {
        return "data: " + new JSONObject().put("choices", new JSONArray().put(
                new JSONObject().put("delta", new JSONObject().put("content", text)))) + "\r\n\r\n";
    }

    private static InputStream bytes(String text) {
        return new ByteArrayInputStream(text.getBytes(StandardCharsets.UTF_8));
    }

    private static void check(boolean ok, String what) { if (!ok) throw new AssertionError(what); }
    private interface Until { boolean ready(CaptionTranslator.Frame frame); }

    private static void waitFor(CaptionTranslator t, long ms, Until until) throws Exception {
        long expires = System.nanoTime() + TimeUnit.SECONDS.toNanos(16);
        while (System.nanoTime() < expires) {
            if (until.ready(t.update(ms))) return;
            Thread.sleep(10);
        }
        throw new AssertionError("Timed out at " + ms + "ms: " + t.update(ms).status + ", calls=" + calls.size());
    }

    private static List<CaptionCue> track(int n) {
        List<CaptionCue> result = new ArrayList<>();
        for (int i = 0; i < n; i++) result.add(new CaptionCue(i * 5000L, i * 5000L + 5000, "Dialogue " + i));
        return result;
    }

    private static void hour() throws Exception {
        check(CaptionTranslator.estimate(10000, 10, 81, 1000).equals("约剩 1:20"), "Network ETA");
        check(CaptionTranslator.estimate(10000, 1, 719, 0).equals("估算中"), "Insufficient sample");
        List<CaptionCue> cues = track(720);
        block = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("hour", "en", cues, SETTINGS, 3600000);
            waitFor(t, 900000, f -> f.translation.equals("译180"));
            t.displayAt(900000);
            check(t.debugInfo().current.equals("初翻 · 在线") && t.debugInfo().percent.equals("0%"), "Live draft");
            Fixture first = calls.get(0);
            check(first.target.equals("180-719 0-179") && first.input.contains("Dialogue 719")
                    && first.input.contains("\"Dialogue 0\""), "One hour, full context, playhead first");
            check(t.update(900000).translatedCount == 1 && first.finished.getCount() == 1, "Visible before EOF");
            first.release.countDown();
            waitFor(t, 900000, f -> f.translatedCount == 720);
            check(first.finished.await(2, TimeUnit.SECONDS) && calls.size() == 1, "One request for 60 minutes");
            t.setTrack("hour", "en", cues, SETTINGS, 3600000);
            waitFor(t, 0, f -> f.translatedCount == 720);
            waitFor(t, 0, f -> !t.displayAt(0).translation.isEmpty());
            check(t.debugInfo().current.contains("本地缓存") && !t.debugInfo().percent.equals("100%"),
                    "Cached drafts do not count as completed reviews");
            check(t.update(3599000).translation.equals("译719") && calls.size() == 1, "Complete journal, no rebilling");
        }
        calls.clear();
        block = false;
    }

    private static void proof() throws Exception {
        reviews.clear();
        List<CaptionCue> cues = track(4);
        CaptionCache drafts = CaptionCache.open(cache, "review", "en", SETTINGS, cues);
        for (int i = 0; i < cues.size(); i++) drafts.append(i, "译" + i);
        rejectOne = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("review", "en", cues, SETTINGS, 20000);
            waitFor(t, 0, f -> t.debugInfo().percent.equals("75%"));
            check(t.displayAt(5000).translation.equals("译1") && t.debugInfo().current.startsWith("初翻"),
                    "Reject an incorrect number, retain the draft");
            check(reviews.size() == 1 && reviews.get(0).input.contains("\"译1\"")
                    && reviews.get(0).input.contains("Dialogue 1"), "Review must see both source and draft");
            rejectOne = false;
            waitFor(t, 5000, f -> t.debugInfo().percent.equals("100%"));
            check(t.displayAt(5000).translation.equals("译1") && t.debugInfo().current.startsWith("初翻"),
                    "A new proof must not change a paused screen");
            check(reviews.size() == 2 && reviews.get(1).target.equals("1"), "Retry only the failed row");
            check(t.displayAt(10000).translation.equals("精校2") && t.debugInfo().current.equals("精校 · 本地缓存"),
                    "Next screen uses proof");
            check(t.displayAt(5000).translation.equals("精校1"), "Rewind picks up late proof");
            check(t.displayAt(0).translation.equals("译0") && t.debugInfo().current.startsWith("精校"),
                    "Explicitly approved draft");
            check(reviews.get(1).finished.await(2, TimeUnit.SECONDS), "Journal flushed");
            t.setTrack("review", "en", cues, SETTINGS, 20000);
            waitFor(t, 5000, f -> t.debugInfo().percent.equals("100%"));
            check(t.displayAt(5000).translation.equals("精校1") && t.debugInfo().current.equals("精校 · 本地缓存")
                    && calls.isEmpty() && reviews.size() == 2, "No duplicate billing for cached proofs");
        }
    }

    private static void terminal() throws Exception {
        calls.clear();
        reviews.clear();
        File audit = new File(cache,"trace");
        CaptionAudit.use(audit);
        List<CaptionCue> cues = track(208);
        CaptionCache drafts = CaptionCache.open(cache,"terminal","en",SETTINGS,cues);
        CaptionCache proofs = CaptionCache.open(cache,"terminal","en",SETTINGS,cues,true);
        for (int i = 0; i < cues.size(); i++) {
            drafts.append(i, "译"+i);
            if (i >= 8) proofs.append(i, "精校"+i, "译"+i);
        }
        rejectEight = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("terminal","en",cues,SETTINGS,1040000,cues);
            waitFor(t,0,f -> t.debugInfo().percent.equals("96%") && !reviews.isEmpty());
            waitFor(t,0,f -> {
                check(!t.debugInfo().warning, "Row rejection must not show a network retry warning");
                return t.debugInfo().percent.equals("100%");
            });
            t.displayAt(0);
            check(t.debugInfo().current.equals("初翻 · 本地缓存")
                    && t.debugInfo().detail.equals("精校 200 句 · 初翻 8 句"), "Terminal fallback counts");
            t.displayAt(50000);
            check(t.debugInfo().current.equals("精校 · 本地缓存") && calls.isEmpty()
                    && reviews.get(1).input.contains("numbers"), "Saved proofs and retry reasons");
            File[] files = audit.listFiles((d,name) -> name.endsWith(".jsonl"));
            check(files != null && files.length == 1, "One trace per track");
            int failed = 0;
            for (int n=0; n<100 && failed < 24; n++) {
                Thread.sleep(10);
                failed = 0;
                try (BufferedReader in = new BufferedReader(new InputStreamReader(new FileInputStream(files[0]), "UTF-8"))) {
                    check(new JSONObject(in.readLine()).getJSONArray("cues").length()==208, "Source snapshot");
                    check(new JSONObject(in.readLine()).getString("stage").equals("cache"), "Cache snapshot");
                    String line;
                    while ((line=in.readLine()) != null) {
                        JSONObject event = new JSONObject(line);
                        check(event.getInt("http")==200 && !line.contains(SETTINGS.apiKey), "HTTP status, no credentials");
                        JSONArray rows = event.getJSONArray("rows");
                        for (int i=0; i<rows.length(); i++) {
                            check(rows.getJSONArray(i).getString(4).equals("numbers"), "Record rejection reason");
                            failed++;
                        }
                        if (failed == 24) check(event.getLong("retryMs")==0, "Stop after three attempts");
                    }
                }
            }
            check(failed==24 && reviews.size()==3, "Eight adjacent failures must finish in three batches");
        } finally {
            rejectEight = false;
            CaptionAudit.use(null);
            reviews.clear();
        }
    }

    private static void concurrent() throws Exception {
        block = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("long", "en", track(2160), SETTINGS, 10800000);
            waitFor(t, 3600000, f -> f.translatedCount == 6);
            check(calls.size() == 6, "Six simultaneous streams");
            List<Long> times = new ArrayList<>();
            for (int i = 0; i < 6; i++) {
                Fixture call = calls.get(i);
                int low = (i + 2) % 6 * 360;
                check(call.target.equals(low + "-" + (low + 359)), "Disjoint 30-minute IDs, playhead first");
                check(call.input.contains("Dialogue 2159") && call.input.contains("\"Dialogue 0\""), "Shared context");
                check(call.finished.getCount() == 1, "Earlier calls still waiting");
                times.add(TimeUnit.NANOSECONDS.toMillis(call.started - calls.get(0).started));
                if (i > 0) check(times.get(i) - times.get(i - 1) >= 1900, "Stagger calls");
            }
            System.out.println("3h / 2160 cues: six open streams, start times (ms) " + times);
            for (Fixture call : calls) call.release.countDown();
            waitFor(t, 3600000, f -> f.translatedCount == 2160);
            for (Fixture call : calls) check(call.finished.await(2, TimeUnit.SECONDS), "Streams finished");
            check(t.update(1799999).translation.equals("译359") && t.update(1800000).translation.equals("译360"),
                    "Exact segment boundary");
            t.setTrack("long", "en", track(2160), SETTINGS, 10800000);
            waitFor(t, 0, f -> f.translatedCount == 2160);
            check(calls.size() == 6, "All parallel cache writes readable");
        }
        calls.clear();
        block = false;
    }

    private static void recovery() throws Exception {
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            truncate = true;
            t.setTrack("cut", "en", track(5), SETTINGS, 25000);
            waitFor(t, 0, f -> f.translatedCount == 1);
            check(calls.get(0).finished.await(2, TimeUnit.SECONDS), "Truncation");
            truncate = false;
            waitFor(t, 0, f -> f.translatedCount == 5);
            check(calls.get(1).target.equals("1-4"), "Only missing IDs after truncation");
            calls.clear();
            block = true;
            t.setTrack("seek", "en", track(30), SETTINGS, 150000);
            waitFor(t, 0, f -> f.translatedCount == 1);
            long seek = System.nanoTime();
            waitFor(t, 100000, f -> f.translation.equals("译20"));
            check(System.nanoTime() - seek < TimeUnit.MILLISECONDS.toNanos(1400), "Do not wait for stagger on seek");
            check(calls.get(0).finished.await(2, TimeUnit.SECONDS) && calls.get(1).target.equals("20-23"),
                    "Seek cancels stale stream and keeps prior results");
            t.pause();
            check(calls.get(1).finished.await(2, TimeUnit.SECONDS), "Hide disconnects");
            check(t.update(100000).translatedCount == 2, "Cancelled stream cannot overwrite");
            block = false;
            t.resume();
            waitFor(t, 100000, f -> f.translatedCount == 30);
            check(calls.size() == 4 && calls.get(2).target.equals("21-29") && calls.get(3).target.equals("1-19")
                    && calls.get(2).input.contains("\"Dialogue 0\""),
                    "Resume just the missing tail with full context, then backfill missing earlier IDs separately");
            calls.clear();
            status = 401;
            t.setTrack("failure", "en", track(3), SETTINGS, 3600001);
            waitFor(t, 0, f -> t.persistentNotice().contains("密钥"));
            check(t.debugInfo().warning && t.debugInfo().detail.equals("401 已停"), "Rejected credentials");
            check(calls.size() == 1, "No retries after invalid key");
            calls.clear();
            status = 429;
            t.setTrack("limited", "en", Arrays.asList(new CaptionCue(0,1000,"A"), new CaptionCue(1800000,1801000,"B")),
                    SETTINGS, 3600001);
            waitFor(t, 0, f -> !f.status.isEmpty());
            Thread.sleep(2100);
            check(t.debugInfo().warning && t.debugInfo().detail.contains("429"), "Retry countdown");
            t.update(1800000);
            Thread.sleep(100);
            check(calls.size() == 1 && calls.get(0).target.equals("0")
                    && !calls.get(0).input.contains("Checklist"), "Single ID needs no anchor; 429 pauses all segments");
        }
    }

    public static void main(String[] args) throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> !"https".equals(protocol) ? null : new URLStreamHandler() {
            protected URLConnection openConnection(URL url) { return new Fixture(url); }
        });
        cache = new File(args[0], "caption-check-" + UUID.randomUUID());
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            List<CaptionCue> overlap = Arrays.asList(new CaptionCue(2000, 3000, "B"), new CaptionCue(0, 5000, "A"));
            t.setTrack("video", "en", overlap, TranslationSettings.defaults(), 0);
            check(t.update(1500).source.equals("A") && t.update(2000).source.equals("B"), "Sort and overlap");
            check(t.update(3000).source.equals("A") && t.update(5000).source.isEmpty(), "End-exclusive interval");
            check(calls.isEmpty(), "No key, no network");
        }
        hour();
        proof();
        terminal();
        concurrent();
        recovery();
        System.out.println("Full transcript, stream delivery, parallel journal, seeking, cancellation and retry checks passed.");
    }
}
