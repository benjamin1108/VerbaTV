package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import javax.net.ssl.HttpsURLConnection;
import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.SocketTimeoutException;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.security.cert.Certificate;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.atomic.AtomicBoolean;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import static dev.luma.youtubetv.CaptionPatchChecks.check;
import static dev.luma.youtubetv.CaptionPatchChecks.reject;

public final class CaptionReviewQueueChecks {
    private static final String ZH = "简体中文";
    private static volatile boolean failNextChoicesWithTimeout;
    private static volatile CountDownLatch bgGate;
    private static volatile CountDownLatch bgEntered;
    private static final List<String> requestLog = new CopyOnWriteArrayList<>();

    private static TranslationSettings profile(String accountEmail, boolean reviewOn) throws Exception {
        TranslationAccount.selected = TranslationSettings.Identity.signed("User", accountEmail, null, null);
        TranslationSettings.Profile p = TranslationSettings.profile(null);
        p.put(TranslationSettings.Provider.DASHSCOPE_CN, "fixture-not-a-key", "deepseek-v4.1-flash-1214");
        p.save(null, TranslationSettings.Provider.DASHSCOPE_CN, ZH, TranslationSettings.BILINGUAL, reviewOn);
        return TranslationSettings.load(null);
    }

    private static List<CaptionCue> makeTrack(int count) {
        List<CaptionCue> cues = new ArrayList<>();
        for (int i = 0; i < count; i++) {
            cues.add(new CaptionCue(i * 2500L, i * 2500L + 2100L, "Sentence number " + i + " here.",
                    i, i, false, true, null, null));
        }
        return cues;
    }

    private static final class MockCall extends HttpsURLConnection {
        final ByteArrayOutputStream sent = new ByteArrayOutputStream();

        MockCall(URL u) { super(u); }
        public void connect() {}
        public void disconnect() {}
        public boolean usingProxy() { return false; }
        public String getCipherSuite() { return "fixture"; }
        public Certificate[] getLocalCertificates() { return null; }
        public Certificate[] getServerCertificates() { return null; }
        public OutputStream getOutputStream() { return sent; }
        public int getResponseCode() { return 200; }

        private static InputStream sse(String content) throws Exception {
            JSONObject chunk = new JSONObject().put("choices", new JSONArray().put(
                    new JSONObject().put("delta", new JSONObject().put("content", content))));
            String payload = "data: " + chunk + "\n\ndata: {\"choices\":[{\"finish_reason\":\"stop\"}]}\n\ndata: [DONE]\n\n";
            return new ByteArrayInputStream(payload.getBytes(StandardCharsets.UTF_8));
        }

        public InputStream getInputStream() throws IOException {
            try {
                JSONObject body = new JSONObject(sent.toString("UTF-8"));
                String user = body.getJSONArray("messages").getJSONObject(1).getString("content");
                Matcher titleMatch = Pattern.compile("Video title: \"([^\"]*)\"").matcher(user);
                String title = titleMatch.find() ? titleMatch.group(1) : "choices";
                if (title.startsWith("BG-") && bgGate != null) {
                    if (bgEntered != null) bgEntered.countDown();
                    if (!bgGate.await(5, TimeUnit.SECONDS)) throw new SocketTimeoutException("bg gate");
                }
                requestLog.add(title + ":" + (user.contains("Translate ONLY") ? "draft"
                        : user.contains("All paired rows") ? "issues"
                        : user.contains("可改编号 ") ? "replacements"
                        : user.contains("终审版本 ") ? "choices" : "other"));

                if (user.contains("Translate ONLY these IDs")) {
                    JSONArray rows = new JSONArray();
                    int ck = user.indexOf("Checklist [ID,end words]: ");
                    if (ck >= 0) {
                        int lineEnd = user.indexOf('\n', ck);
                        JSONArray checklist = new JSONArray(user.substring(ck + "Checklist [ID,end words]: ".length(), lineEnd));
                        for (int i = 0; i < checklist.length(); i++) {
                            JSONArray pair = checklist.getJSONArray(i);
                            int id = pair.getInt(0);
                            rows.put(new JSONArray().put(id).put(pair.getString(1)).put("初稿" + id));
                        }
                    } else {
                        Matcher m = Pattern.compile("order \\(inclusive ranges\\): ([0-9 -]+)").matcher(user);
                        check(m.find(), "missing draft ranges");
                        for (String part : m.group(1).trim().split("\\s+")) {
                            String[] bounds = part.split("-");
                            int a = Integer.parseInt(bounds[0]);
                            int b = bounds.length > 1 ? Integer.parseInt(bounds[1]) : a;
                            for (int id = a; id <= b; id++) {
                                rows.put(new JSONArray().put(id).put("初稿" + id));
                            }
                        }
                    }
                    return sse(new JSONObject().put("cues", rows).toString());
                }
                if (user.contains("All paired rows")) {
                    Matcher rev = Pattern.compile("version: ([0-9a-f]{12})").matcher(user);
                    check(rev.find(), "missing audit version");
                    return sse("{\"version\":\"" + rev.group(1) + "\",\"issues\":[[1,\"meaning\"]]}");
                }
                if (user.contains("可改编号 ")) {
                    Matcher rev = Pattern.compile("version: ([0-9a-f]{12})").matcher(user);
                    check(rev.find(), "missing repair version");
                    return sse("{\"version\":\"" + rev.group(1) + "\",\"replacements\":[[1,\"精校后1\"]]}");
                }
                if (user.contains("终审版本 ")) {
                    if (failNextChoicesWithTimeout) {
                        failNextChoicesWithTimeout = false;
                        throw new SocketTimeoutException("simulated transient read timeout");
                    }
                    check(user.contains("逐行对照 [编号,状态,英文,原译,候选]:"), "choices must include per-row alignment");
                    Matcher rev = Pattern.compile("终审版本 ([0-9a-f]{12})").matcher(user);
                    check(rev.find(), "missing choices version");
                    Matcher count = Pattern.compile("共(\\d+)组").matcher(user);
                    check(count.find(), "missing group count");
                    int n = Integer.parseInt(count.group(1));
                    JSONArray votes = new JSONArray();
                    for (int i = 0; i < n; i++) votes.put(new JSONArray().put(i).put("use"));
                    return sse("{\"version\":\"" + rev.group(1) + "\",\"choices\":" + votes + "}");
                }
                throw new IOException("unexpected request");
            } catch (IOException io) {
                throw io;
            } catch (Exception e) {
                throw new IOException(e);
            }
        }
    }

    private static void testNumbersAndMultiSpanBatching() throws Exception {
        // 1. Chinese numerals and ASR 'th000' equivalence without weakening numeric checks.
        check(CaptionReview.sameNumbers("Not the 9 O'Clock News", "《不是九点新闻》"), "9 <-> 九");
        check(CaptionReview.sameNumbers("at position a th000 here", "位于位置一千处"), "th000 <-> 一千");
        check(CaptionReview.sameNumbers("Only 24 frames.", "只有二十四帧。"), "24 <-> 二十四");
        check(CaptionReview.sameNumbers("10 days, two days ago,", "十天、两天前、"), "10 + two <-> 十 + 两");
        check(!CaptionReview.sameNumbers("Only 24 frames.", "只有二十四帧和两帧。"), "reject hallucinated 两");
        check(!CaptionReview.sameNumbers("Only 24 frames.", "只有二十五帧。"), "24 != 二十五");
        check(!CaptionReview.sameNumbers("Only 24 frames.", "帧数很少。"), "24 != missing");
        check(CaptionReview.sameNumbers("all sorts of stuff", "什么乱七八糟的都有"), "idiom without source digits");
        check(CaptionReview.missingNegation("We haven't forgotten how to listen.", "但我们忘了如何倾听。"),
                "detect dropped negation");
        check(!CaptionReview.missingNegation("We haven't forgotten how to listen.", "我们并没有忘记如何倾听。"),
                "preserved negation");

        // 2. 20 disjoint spans on a 220-cue video pack into <= 8 requests instead of failing with too_many.
        List<CaptionCue> cues = new ArrayList<>();
        String[] drafts = new String[220];
        for (int i = 0; i < 220; i++) {
            cues.add(new CaptionCue(i * 2000L, i * 2000L + 1800L, "Line " + i));
            drafts[i] = "初译" + i;
        }
        CaptionPatch plan = CaptionPatch.create(cues, drafts, ZH, "LongVideo", "Channel");
        StringBuilder issues = new StringBuilder();
        for (int k = 0; k < 20; k++) {
            if (k > 0) issues.append(',');
            issues.append('[').append(k * 10 + 1).append(",\"meaning\"]");
        }
        CaptionRepairs packed = plan.repairs("{\"version\":\"" + plan.version + "\",\"issues\":[" + issues + "]}");
        check(packed.size() <= CaptionRepairs.MAX_REQUESTS && packed.size() >= 1,
                "20 disjoint issues packed within MAX_REQUESTS: " + packed.size());
        String firstPrompt = packed.input();
        check(firstPrompt.contains("待校 [1,") && firstPrompt.contains("只读 [2,") && !firstPrompt.contains("待校 [2,"),
                "intermediate rows remain strictly read-only");
        // Editing an unauthorized read-only row inside a multi-span batch still rejects immediately.
        reject(() -> packed.take("{\"version\":\"" + packed.version() + "\",\"replacements\":[[2,\"越界修改2\"]]}"),
                "unauthorized row in multi-span batch");

        // 3. Contiguous 17-row shift stays in a single contiguous span (not chopped at 6) and accepts [start,end,reason].
        CaptionRepairs shift17 = plan.repairs("{\"version\":\"" + plan.version
                + "\",\"issues\":[[180,196,\"alignment\"]]}");
        check(shift17.size() == 1 && shift17.input().contains("180,181") && shift17.input().contains("195,196"),
                "17-row contiguous shift kept together");

        // 4. Boundary echo detection during multi-batch orchestration: causesBoundaryEcho identifies
        // a batch that would echo an untouched read-only neighbor so the orchestrator can skip that span,
        // while direct CaptionRepairs.finish() stays strictly atomic.
        List<CaptionCue> echoCues = new ArrayList<>();
        String[] echoDrafts = new String[60];
        for (int i = 0; i < 60; i++) {
            echoCues.add(new CaptionCue(i * 2000L, i * 2000L + 1900L, "Distinct thought " + (char) ('A' + (i % 20)) + " " + i));
            echoDrafts[i] = "独立句子" + i;
        }
        echoCues.set(1, new CaptionCue(2000, 3900, "First distinct action"));
        echoCues.set(2, new CaptionCue(3950, 5900, "Second distinct action"));
        echoDrafts[1] = "第一项动作";
        echoDrafts[2] = "在观众面前滑冰";
        CaptionPatch echoPlan = CaptionPatch.create(echoCues, echoDrafts, ZH, "EchoTest", "Channel");
        CaptionRepairs twoBatches = echoPlan.repairs("{\"version\":\"" + echoPlan.version
                + "\",\"issues\":[[1,\"alignment\"],[50,\"meaning\"]]}");
        check(twoBatches.size() == 2, "two separate batches");
        String echoReply = "{\"version\":\"" + twoBatches.version() + "\",\"replacements\":[[1,\"无法在观众面前滑冰\"]]}";
        check(twoBatches.causesBoundaryEcho(echoReply), "detect boundary echo against untouched neighbor");
        twoBatches.take(twoBatches.skipCurrentJson());
        twoBatches.take("{\"version\":\"" + twoBatches.version() + "\",\"replacements\":[[50,\"修正后的第五十句\"]]}");
        CaptionPatch.Result pruned = twoBatches.finish();
        check(pruned.count == 1 && pruned.text(1, echoDrafts).equals("第一项动作")
                && pruned.text(50, echoDrafts).equals("修正后的第五十句"),
                "offending echo batch skipped while independent valid batch survived");
    }

    private static void testWakeTimingAndQueue(File dir) throws Exception {
        TranslationSettings s = profile("queue@example.invalid", true);

        // 1. Boundary-aligned UI wake scheduling
        List<CaptionCue> timed = makeTrack(4); // 0..2100, 2500..4600, ...
        try (CaptionTranslator tr = new CaptionTranslator(dir)) {
            tr.setTrack("wake", "asr", timed, s, 12000);
            check(tr.nextWakeMs(2475, 1f, false) == 100L, "paused playback uses 100ms idle poll");
            check(tr.nextWakeMs(2475, 1f, true) == 25L, "playing wakes directly on upcoming 2500ms cue start");
            check(tr.nextWakeMs(2496, 1f, true) == 8L, "minimum 8ms floor near boundary");
            check(tr.nextWakeMs(1000, 1f, true) == 40L, "active playback caps poll at 40ms");
        }

        // 2. Transient SocketTimeoutException recovery on choices
        requestLog.clear();
        failNextChoicesWithTimeout = true;
        try (CaptionTranslator tr = new CaptionTranslator(dir)) {
            tr.setTrack("timeout-recover", "asr", makeTrack(6), s, 18000, null, "TimeoutVideo", "Ch");
            for (int i = 0; i < 300 && tr.debugInfo().processed < 6; i++) {
                tr.displayAt(100);
                Thread.sleep(10);
            }
            check(tr.debugInfo().processed == 6 && !tr.debugInfo().warning
                    && tr.displayAt(2600).translation.equals("精校后1"),
                    "transient SocketTimeoutException retried and succeeded");
        }

        // 3. Cross-video background queue: max 5 videos, foreground priority preemption, and warm cache hit on return
        requestLog.clear();
        try (CaptionReviewQueue queue = new CaptionReviewQueue(dir);
             CaptionTranslator player = new CaptionTranslator(dir, queue)) {
            bgGate = new CountDownLatch(1);
            // User rapidly browses through 6 videos (BG-0 .. BG-5) then stops playback.
            for (int v = 0; v < 6; v++) {
                List<CaptionCue> track = makeTrack(6);
                player.setTrack("vid-" + v, "asr", track, s, 18000, null, "BG-" + v, "Ch");
            }
            // Leaving playback hands vid-5 to background; total tasks (vid-1..vid-5) capped at MAX_TASKS (5), vid-0 evicted!
            bgEntered = new CountDownLatch(1);
            player.pause(true);
            check(queue.queuedCount() <= CaptionReviewQueue.MAX_TASKS, "queue exceeded 5 tasks: " + queue.queuedCount());
            check(queue.evictedCount() >= 1, "oldest 6th task must be evicted");
            check(bgEntered.await(2, TimeUnit.SECONDS), "background worker did not start when player became idle");

            // Opening a foreground video FG-NOW immediately preempts background work!
            AtomicBoolean fgDone = new AtomicBoolean(false);
            player.resume();
            player.setTrack("fg-now", "asr", makeTrack(6), s, 18000, null, "FG-NOW", "Ch");
            // Release gate AFTER foreground took priority; FG-NOW must finish while background yields.
            bgGate.countDown();
            bgGate = null;
            for (int i = 0; i < 300; i++) {
                player.displayAt(100);
                if (player.debugInfo().processed == 6) {
                    fgDone.set(true);
                    break;
                }
                Thread.sleep(10);
            }
            check(fgDone.get() && player.displayAt(2600).translation.equals("精校后1"), "foreground review completed first");
            check(queue.preemptedCount() >= 1, "foreground playback must preempt active background job");

            // Once foreground finishes (or player stops), the remaining 5 background videos finish into disk cache.
            player.pause(false);
            for (int i = 0; i < 400 && queue.queuedCount() > 0; i++) Thread.sleep(15);
            check(queue.queuedCount() == 0 && queue.completedCount() == 5,
                    "expected 5 background videos completed, got " + queue.completedCount());

            // Re-opening vid-5 hits warm draft + review cache with ZERO new network calls!
            int beforeReopen = requestLog.size();
            player.resume();
            player.setTrack("vid-5", "asr", makeTrack(6), s, 18000, null, "BG-5", "Ch");
            for (int i = 0; i < 150 && player.debugInfo().processed < 6; i++) {
                player.displayAt(2600);
                Thread.sleep(10);
            }
            check(player.displayAt(2600).translation.equals("精校后1") && requestLog.size() == beforeReopen,
                    "re-opening background-reviewed video must hit cache with 0 API calls");

            // Account switch immediately invalidates any queued jobs from previous account.
            bgGate = new CountDownLatch(1);
            bgEntered = new CountDownLatch(1);
            player.setTrack("acc1-vid", "asr", makeTrack(6), s, 18000, null, "BG-ACC1", "Ch");
            player.pause(true);
            check(bgEntered.await(2, TimeUnit.SECONDS), "acc1 background started");
            profile("second-user@example.invalid", true);
            queue.onAccountOrSettingsChanged();
            bgGate.countDown();
            bgGate = null;
            for (int i = 0; i < 100 && queue.queuedCount() > 0; i++) Thread.sleep(10);
            check(queue.queuedCount() == 0, "account switch must purge old account jobs");
            player.close();
            queue.close();
            check(player.awaitStopped(2, TimeUnit.SECONDS) && queue.awaitStopped(2, TimeUnit.SECONDS), "clean shutdown");
        }
    }

    public static void main(String[] args) throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> !"https".equals(protocol) ? null : new URLStreamHandler() {
            protected URLConnection openConnection(URL u) { return new MockCall(u); }
        });
        testNumbersAndMultiSpanBatching();
        File dir = Files.createTempDirectory(new File(args[0]).toPath(), "bgqueue").toFile();
        testWakeTimingAndQueue(dir);
        System.out.println("Multi-span repair batching, Chinese numerals, transient timeout retry, boundary sync and 5-video background queue passed.");
    }
}
