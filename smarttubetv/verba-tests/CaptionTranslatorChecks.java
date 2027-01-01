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
            "fixture-key", "test-model", "简体中文", TranslationSettings.BILINGUAL, true);
    private static final List<Fixture> calls = new CopyOnWriteArrayList<>();
    private static final List<Fixture> reviews = new CopyOnWriteArrayList<>();
    private static volatile int status = 200;
    private static volatile boolean block, truncate, rejectOne, rejectEight;
    private static File cache;
    private static volatile boolean mergeStart, rejectFull, rejectFullDraft, holdReview;
    private static final String MERGED = "我以为我们已经解决了那个问题。";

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
                if ((review ? rejectFull : rejectFullDraft) && input.startsWith("Full transcript.")) return 413;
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
                    if (holdReview && !release.await(10, TimeUnit.SECONDS)) throw new IOException("held review timeout");
                    JSONArray rows = new JSONArray();
                    if (mergeStart && id == 0) {
                        rows.put(new JSONArray().put(0).put(2).put(MERGED));
                        ids.subList(0, 3).clear();
                    }
                    for (int i : ids) rows.put(new JSONArray().put(i).put(i).put(rejectEight && i < 8 ? "错误" : i == 0 ? "="
                            : rejectOne && i == 1 ? "数字丢失" : "精校" + i));
                    return bytes(delta(new JSONObject().put("cues", rows).toString()) + "data: [DONE]\n\n");
                }
                boolean anchored = input.contains("Checklist [ID,end words]");
                String anchor = anchored ? "\"Dialogue " + id + "\"," : "";
                String prefix = delta("{\"cues\":[[" + id + "," + anchor + "\"译") + delta(id + "\"]");
                if (truncate) return bytes(prefix + delta(",[1,\"半条") + "data: [DONE]\n\n");
                StringBuilder rest = new StringBuilder();
                for (int i = 1; i < ids.size(); i++) {
                    JSONArray row = new JSONArray().put(ids.get(i));
                    if (anchored) row.put("Dialogue " + ids.get(i));
                    rest.append(',').append(row.put("译" + ids.get(i)));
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
        check(CaptionTranslator.waiting("首批精校", 16450).equals("等待首批精校结果，已等 16 秒")
                && CaptionTranslator.waiting("初翻", -1).equals("正在准备初翻")
                && CaptionTranslator.waiting("精校", 90000).equals("等待精校结果，已等 90 秒"),
                "Name the delayed stage without an unreliable ETA");
        check(CaptionTranslator.mediaTime(318900).equals("05:18")
                && CaptionTranslator.mediaTime(3732000).equals("1:02:12"), "Video timeline, not a countdown");
        List<CaptionCue> cues = track(720);
        block = true;
        CaptionTranslator session = new CaptionTranslator(cache);
        try (CaptionTranslator t = session) {
            t.setTrack("hour", "en", cues, SETTINGS, 3600000);
            waitFor(t, 900000, f -> f.translation.equals("译180"));
            t.displayAt(900000);
            check(t.debugInfo().current.equals("当前显示初翻字幕") && t.debugInfo().processed == 0
                    && t.debugInfo().progress().equals("已翻译 1/720 条　已精校 0 条"), "Live draft");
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
            check(t.debugInfo().current.contains("来自缓存") && t.debugInfo().processed < 720,
                    "Cached drafts do not count as completed reviews");
            check(t.update(3599000).translation.equals("译719") && calls.size() == 1, "Complete journal, no rebilling");
        }
        // A cancelled transport can still be inside getResponseCode(). Do not let its
        // final receipt arrive in the next case's request ledger after reviews.clear().
        check(session.awaitStopped(2,TimeUnit.SECONDS), "Closed hour session must drain its workers");
        calls.clear();
        block = false;
    }

    private static void global() throws Exception {
        reviews.clear();
        List<CaptionCue> cues = track(61);
        cues.set(0, new CaptionCue(0,350,"I thought"));
        cues.set(1, new CaptionCue(350,1100,"we had already"));
        cues.set(2, new CaptionCue(1100,2600,"fixed that problem."));
        String[] first = {"我以为", "我们已经", "解决了那个问题。"};
        for (String key : new String[]{"global","context-limit"}) {
            CaptionCache drafts = CaptionCache.open(cache,key,"en",SETTINGS,cues);
            for (int i=0; i<cues.size(); i++) drafts.append(i, i<3 ? first[i] : "译"+i);
        }
        mergeStart = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("global","en",cues,SETTINGS,305000,null,"Opening and closing remarks");
            waitFor(t,0,f -> t.debugInfo().processed == cues.size());
            check(reviews.size()==3 && reviews.get(0).target.equals("0-23") && reviews.get(1).target.equals("24-47")
                    && reviews.get(2).target.equals("48-60"), "24 targets per batch, tail covered");
            String prefix = reviews.get(0).input.split("Read-only approved")[0];
            for (Fixture review : reviews) {
                check(review.input.startsWith(prefix) && review.input.contains("Opening and closing remarks")
                        && review.input.contains("[0,0,350,") && review.input.contains("Dialogue 60")
                        && review.input.contains("fixed that problem."), "Stable global context, including distant rows");
            }
            check(reviews.get(1).input.contains("精校23") && reviews.get(1).input.contains("译24"),
                    "Approved context separate from target drafts");
            check(t.displayAt(0).translation.equals(MERGED) && t.displayAt(350).translation.equals(MERGED)
                    && t.displayAt(1100).translation.equals(MERGED) && t.displayAt(2599).translation.equals(MERGED)
                    && t.displayAt(2600).translation.isEmpty(), "Whole merged screen, exact end");
            check(reviews.get(2).finished.await(2,TimeUnit.SECONDS),"Group journal flushed");
            t.setTrack("global","en",cues,SETTINGS,305000,null,"Opening and closing remarks");
            waitFor(t,0,f -> t.debugInfo().processed == cues.size());
            check(t.displayAt(900).translation.equals(MERGED) && reviews.size()==3 && calls.isEmpty(),
                    "Restored whole group, no new requests");
            reviews.clear();
            rejectFull = true;
            t.setTrack("context-limit","en",cues,SETTINGS,305000);
            waitFor(t,0,f -> t.debugInfo().processed == 24);
            check(reviews.size()==2 && reviews.get(0).input.contains("Dialogue 60")
                    && reviews.get(1).input.startsWith("Excerpt.") && !reviews.get(1).input.contains("Dialogue 60")
                    && t.debugInfo().detail.contains("局部精校"), "413 selects bounded context with visible fallback");
        } finally {
            mergeStart = rejectFull = false;
            reviews.clear();
        }
    }

    private static void smallerDraft() throws Exception {
        rejectFullDraft = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("too-large","en",track(400),SETTINGS,2000000);
            waitFor(t,0,f -> f.translatedCount > 0);
            check(calls.size()==2 && calls.get(0).input.contains("Dialogue 399")
                    && calls.get(1).input.startsWith("Excerpt.") && !calls.get(1).input.contains("Dialogue 399")
                    && calls.get(1).target.equals("0-47"), "An oversized draft actually shrinks on retry");
        } finally {
            rejectFullDraft = false;
            calls.clear();
        }
    }

    private static void proof() throws Exception {
        reviews.clear();
        List<CaptionCue> cues = track(4);
        CaptionCache drafts = CaptionCache.open(cache, "review", "en", SETTINGS, cues);
        for (int i = 0; i < cues.size(); i++) drafts.append(i, "译" + i);
        rejectOne = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("review", "en", cues, SETTINGS, 20000);
            waitFor(t, 0, f -> t.debugInfo().processed == 3);
            check(t.displayAt(5000).translation.equals("译1") && t.debugInfo().current.startsWith("当前显示初翻字幕"),
                    "Reject an incorrect number, retain the draft");
            check(reviews.size() == 1 && reviews.get(0).input.contains("\"译1\"")
                    && reviews.get(0).input.contains("Dialogue 1"), "Review must see both source and draft");
            rejectOne = false;
            waitFor(t, 5000, f -> t.debugInfo().processed == cues.size());
            check(t.displayAt(5000).translation.equals("译1") && t.debugInfo().current.startsWith("当前显示初翻字幕"),
                    "A new proof must not change a paused screen");
            check(reviews.size() == 2 && reviews.get(1).target.equals("1"), "Retry only the failed row");
            check(t.displayAt(10000).translation.equals("精校2") && t.debugInfo().current.equals("当前显示精校字幕"),
                    "Next screen uses proof");
            check(t.displayAt(5000).translation.equals("精校1"), "Rewind picks up late proof");
            check(t.displayAt(0).translation.equals("译0") && t.debugInfo().current.startsWith("当前显示精校字幕"),
                    "Explicitly approved draft");
            check(reviews.get(1).finished.await(2, TimeUnit.SECONDS), "Journal flushed");
            t.setTrack("review", "en", cues, SETTINGS, 20000);
            waitFor(t, 5000, f -> t.debugInfo().processed == cues.size());
            check(t.displayAt(5000).translation.equals("精校1") && t.debugInfo().current.equals("当前显示精校字幕 · 来自缓存")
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
        String[] saved = new String[cues.size()];
        for (int i = 0; i < cues.size(); i++) {
            saved[i] = "译"+i;
            drafts.append(i, saved[i]);
            if (i >= 8) proofs.appendProof(new CaptionReview.Group(i,i,"精校"+i), saved);
        }
        rejectEight = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("terminal","en",cues,SETTINGS,1040000,cues);
            waitFor(t,0,f -> t.debugInfo().processed == 200 && !reviews.isEmpty());
            waitFor(t,0,f -> {
                check(!t.debugInfo().warning, "Row rejection must not show a network retry warning");
                return t.debugInfo().processed == cues.size();
            });
            t.displayAt(0);
            check(t.debugInfo().current.equals("当前显示初翻字幕 · 来自缓存")
                    && t.debugInfo().detail.equals("8 条保留初翻")
                    && t.debugInfo().progress().equals("已翻译 208/208 条　已精校 200 条（96%）"), "Terminal fallback counts");
            t.displayAt(50000);
            check(t.debugInfo().current.equals("当前显示精校字幕 · 来自缓存") && calls.isEmpty()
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

    private static void draftOnly() throws Exception {
        calls.clear();
        reviews.clear();
        TranslationSettings off = new TranslationSettings("https://example.test/v1","fixture-key","test-model",
                "简体中文",TranslationSettings.BILINGUAL);
        List<CaptionCue> cues = track(4);
        String[] drafts = {"译0","译1","译2","译3"};
        CaptionCache.open(cache,"draft-only","en",SETTINGS,cues,true)
                .appendProof(new CaptionReview.Group(1,1,"精校1"),drafts);
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("draft-only","en",cues,off,20000);
            waitFor(t,0,f -> f.translatedCount==4);
            check(calls.get(0).finished.await(2,TimeUnit.SECONDS), "Draft saved");
            t.setTrack("draft-only","en",cues,off,20000);
            waitFor(t,5000,f -> f.translatedCount==4);
            for (int i=0;i<30;i++) t.update(5000);
            check(t.displayAt(5000).translation.equals("译1") && t.debugInfo().progress().contains("仅初翻")
                    && t.debugInfo().detail.equals("全片初翻完成") && reviews.isEmpty() && calls.size()==1,
                    "Default off skips requests and cached reviews on both cold and warm starts");
            t.setTrack("draft-only","en",cues,SETTINGS,20000);
            waitFor(t,0,f -> t.debugInfo().reviewed==4);
            check(t.displayAt(5000).translation.equals("精校1") && !reviews.isEmpty() && calls.size()==1,
                    "Re-enable without losing draft cache");
        } finally { calls.clear(); reviews.clear(); }
    }

    private static void statusPanel() throws Exception {
        List<CaptionCue> cues = track(286);
        CaptionCache drafts = CaptionCache.open(cache, "panel", "asr-speech-v1", SETTINGS, cues);
        for (int i = 0; i < cues.size(); i++) drafts.append(i,"译" + i);
        reviews.clear();
        holdReview = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("panel","asr-speech-v1",cues,SETTINGS,1430000);
            waitFor(t,0,f -> !reviews.isEmpty());
            t.displayAt(0);
            CaptionTranslator.DebugInfo info = t.debugInfo();
            check(info.current.equals("当前显示初翻字幕 · 来自缓存 · 英文自动识别")
                    && info.progress().equals("已翻译 286/286 条　已精校 0 条")
                    && info.detail.startsWith("等待首批精校结果"), "Drafts are complete while the first review is pending");
            reviews.get(0).release.countDown();
            waitFor(t,0,f -> t.debugInfo().reviewed == 24);
            check(t.debugInfo().current.equals(info.current) && t.debugInfo().detail.equals("本段已精校到视频 02:00 处"),
                    "Progress may change while the actual displayed draft is frozen");
            t.displayAt(5000);
            check(t.debugInfo().current.equals("当前显示精校字幕 · 英文自动识别")
                    && t.debugInfo().progress().equals("已翻译 286/286 条　已精校 24 条（8%）"),
                    "Separate screen source, full-track counters and local coverage");
        } finally {
            holdReview = false;
            reviews.clear();
        }
        List<CaptionCue> longTrack = track(3577);
        String[] draftsLong = new String[longTrack.size()];
        draftsLong[0] = "译0";
        CaptionCache.open(cache,"long-panel","asr",SETTINGS,longTrack).append(0,draftsLong[0]);
        CaptionCache.open(cache,"long-panel","asr",SETTINGS,longTrack,true)
                .appendProof(new CaptionReview.Group(0,0,"精校0"),draftsLong);
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.pause();
            t.setTrack("long-panel","asr",longTrack,SETTINGS,17885000);
            waitFor(t,0,f -> t.debugInfo().reviewed==1);
            check(t.debugInfo().progress().equals("已翻译 1/3577 条　已精校 1 条")
                    && t.debugInfo().detail.equals("后台翻译已暂停"), "Never show 0% or extrapolate a whole-video ETA");
        }
        status = 503;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("busy","manual",track(2),SETTINGS,10000);
            waitFor(t,0,f -> t.debugInfo().warning);
            check(t.debugInfo().detail.contains("初翻服务暂时不可用（503）") && t.debugInfo().detail.contains("秒后重试"),
                    "Explain service failures and the next retry");
        } finally {
            status = 200;
            calls.clear();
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
            check(t.debugInfo().warning && t.debugInfo().detail.equals("密钥或权限异常（401），已停止重试"), "Rejected credentials");
            check(calls.size() == 1, "No retries after invalid key");
            calls.clear();
            status = 429;
            t.setTrack("limited", "en", Arrays.asList(new CaptionCue(0,1000,"A"), new CaptionCue(1800000,1801000,"B")),
                    SETTINGS, 3600001);
            waitFor(t, 0, f -> !f.status.isEmpty());
            Thread.sleep(2100);
            check(t.debugInfo().warning && t.debugInfo().detail.contains("请求过多（429）") && t.debugInfo().detail.contains("秒后重试"), "Retry countdown");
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
        global();
        smallerDraft();
        proof();
        terminal();
        draftOnly();
        statusPanel();
        concurrent();
        recovery();
        System.out.println("Full transcript, stream delivery, parallel journal, seeking, cancellation and retry checks passed.");
    }
}
