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
    private static final List<String> proofBatches = new java.util.concurrent.CopyOnWriteArrayList<>();
    private static final CountDownLatch repairing = new CountDownLatch(1), allowRepair = new CountDownLatch(1);
    private static volatile boolean partialPreview, join;
    private static volatile String brokenReply;
    private static volatile JSONObject lastInput;
    private static volatile JSONArray supplied;
    private static final List<String> previewBatches = new java.util.concurrent.CopyOnWriteArrayList<>();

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
                JSONObject data = new JSONObject(input);
                lastInput = data;
                JSONArray cues = data.getJSONArray("cues");
                boolean proof = "review".equals(data.getString("stage"));
                String first = cues.getJSONObject(0).getString("text");
                if (proof) {
                    String prompt = body.getJSONArray("messages").getJSONObject(0).getString("content");
                    boolean canJoin = false;
                    for (int n = 0; n < cues.length(); n++)
                        canJoin |= cues.getJSONObject(n).optInt("joinThrough", n) > n;
                    require(canJoin ? data.has("allowedMerges") : prompt.contains("Never combine"),
                            "Merge instructions match real time boundaries");
                    proofBatches.add(first + "/" + cues.length());
                    if (proofBatches.size() == 2) {
                        repairing.countDown();
                        if (!allowRepair.await(5, TimeUnit.SECONDS)) throw new IOException("blocked repair");
                    }
                } else {
                    previewBatches.add(first + "/" + cues.length());
                }
                JSONArray reversed = new JSONArray();
                for (int i = cues.length() - 1; i >= 0; i--) {
                    JSONObject cue = cues.getJSONObject(i);
                    if (proof && proofBatches.size() == 1 && i == 1) continue;
                    if (!proof && partialPreview && i == 1) { partialPreview = false; continue; }
                    reversed.put(new JSONObject().put("id", cue.getInt("id"))
                            .put("text", (proof ? "精 " : "译 ") + cue.getString("text")));
                }
                if (proof && join && cues.length() == 3) {
                    require(cues.getJSONObject(0).getInt("joinThrough") == 1, "Only short adjacent lines may join");
                    reversed = new JSONArray("[{ids:[0,1],text:'他昨天来过。'},{id:2,text:'真的吗？'}]");
                }
                JSONObject message = new JSONObject().put("content", new JSONObject().put("cues",
                        supplied == null ? reversed : supplied).toString());
                String reply = new JSONObject().put("choices",
                        new JSONArray().put(new JSONObject().put("message", message))).toString();
                if (proof && proofBatches.size() == 1) brokenReply = reply;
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
        reviewChecks(cache, settings);
        displayChecks(cache);
        accuracyChecks(cache, settings);
        System.out.println("Caption clock, seek cancellation, whole-track translation, cache and failure checks passed.");
    }

    private static void accuracyChecks(File cache, TranslationSettings settings) throws Exception {
        String benchmark = "a good gross rental yield should be around 1% of the property's value per month.";
        String actual = "This is 1.7% per year";
        List<String> sources = Arrays.asList("Consider this example.", benchmark + " " + actual,
                "The price", "is high.");
        String wrong = "好的毛租金收益率应约为房价每月1%，即每年1.7%";
        try (TranslationService client = new TranslationService()) {
            supplied = new JSONArray().put(new JSONObject().put("id", 0).put("text", wrong));
            try {
                client.translate(settings, sources.subList(1, 2), "Consider this example.", "The price is high.", new int[]{0}, true);
                throw new AssertionError("Two independent statements collapsed into one false conversion");
            } catch (TranslationService.InvalidReply rejected) {
                require(rejected.partial == null || rejected.partial.get(0) == null, "Never cache half a subtitle");
            }
            int sent = requests.get();
            supplied = new JSONArray("[{id:2,text:'这里的年收益率只有1.7%'},{id:0,text:'举个例子'},"
                    + "{id:1,text:'理想月租金约为房价的1%。'},{ids:[3,4],text:'房价很高'}]");
            List<String> result = client.translate(settings, sources, "", "", new int[]{2,3,3,3}, true);
            JSONArray sentRows = lastInput.getJSONArray("cues");
            require(requests.get() == sent + 1 && sentRows.length() == 5
                    && benchmark.equals(sentRows.getJSONObject(1).getString("text"))
                    && actual.equals(sentRows.getJSONObject(2).getString("text")),
                    "Keep both claims as independent IDs within one request");
            require(lastInput.getJSONArray("allowedMerges").toString().equals("[[3,4]]"),
                    "Never offer a merge across a split statement");
            require(result.size() == 4 && result.get(1).equals("理想月租金约为房价的1%。这里的年收益率只有1.7%")
                    && CaptionBatch.width(result, 2) == 2 && CaptionBatch.width(result, 3) == 0,
                    "Reassemble both statements on one clock and preserve unrelated merge metadata");
            for (String bad : new String[]{"年收益率为17%", "月收益率为1.7%", "年收益率很低", "即每年1.7%"}) {
                supplied = new JSONArray("[{id:0,text:'举个例子'},{id:1,text:'理想月租金为房价的1%'},"
                        + "{id:2,text:'" + bad + "'},{id:3,text:'房价'},{id:4,text:'很高'}]");
                try {
                    client.translateBatch(settings, sources);
                    throw new AssertionError("Unsafe numeric translation: " + bad);
                } catch (TranslationService.InvalidReply rejected) {
                    require(rejected.partial != null && rejected.partial.size() == 4 && rejected.partial.get(1) == null
                            && "举个例子".equals(rejected.partial.get(0)) && "很高".equals(rejected.partial.get(3)),
                            "Retry only the affected original subtitle");
                }
            }
            supplied = new JSONArray("[{id:0,text:'该比例为0.5％'},{id:1,text:'相当于每千人中有5人，即0.50%'}]");
            require(client.translate(settings, "The share is .5%. That equals 5 in 1000 or 0.5%.")
                    .equals("该比例为0.5％。相当于每千人中有5人，即0.50%"), "Permit an explicit equivalence");
            require(CaptionPlan.units("Dr. Li lives in the U.S. today. Does he? Yes.") == 3,
                    "Titles and initials are not sentence boundaries");
        } finally { supplied = null; }
        List<CaptionCue> many = new ArrayList<>();
        for (int i = 0; i < 20; i++) many.add(new CaptionCue(1000L*i, 1000L*i+1000, "Part " + i + ". Next. End."));
        int sent = requests.get();
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("dense", "manual", many, settings);
            waitFor(t, 0, f -> f.translatedCount == 20);
            require(requests.get() == sent + 5 && t.displayAt(19000).translation.equals("译 Part 19.译 Next.译 End."),
                    "Reserve three IDs per cue without splitting the timing or exceeding the request limit");
            require(lastInput.getString("before").equals("Part 16. Next. End. Part 17. Next. End.")
                    && lastInput.getString("after").isEmpty(), "Preview includes only neighbouring context");
            t.setTrack("dense", "manual", many, settings);
            waitFor(t, 19000, f -> f.translatedCount == 20);
            require(requests.get() == sent + 5 && t.displayAt(19000).translation.equals("译 Part 19.译 Next.译 End."),
                    "Cache complete subtitles, not individual sentences");
        }
        System.out.println("Multi-sentence translation, percentage facts, timing, partial recovery and remapped merges passed.");
    }

    private static void displayChecks(File cache) throws Exception {
        String ttml = "<tt><body><div><p begin='0s' end='0.96s'>First</p>"
                + "<p begin='1.04s' end='2s'>Next</p><p begin='2s' end='3.14s'>Long</p>"
                + "<p begin='2.35s' end='3s'>Last</p><p begin='3.14s' end='5s'>End</p></div></body></tt>";
        List<CaptionCue> manual = CaptionText.prepare(new EnglishCaptions.Result(
                EnglishCaptions.parse(ttml, false), "manual", "")).cues;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            int blanks = 0, replays = 0;
            // 播放器每 100 ms 刷新一次，覆盖计时器相对于字幕边界的所有起点。
            for (int phase = 0; phase < 100; phase++) {
                t.setTrack("stability", "manual", manual, TranslationSettings.defaults());
                boolean lastSeen = false;
                for (int ms = phase; ms < 5000; ms += 100) {
                    String text = t.displayAt(ms).source;
                    if (text.isEmpty()) blanks++;
                    if ("Last".equals(text)) lastSeen = true;
                    if (lastSeen && "Long".equals(text)) replays++;
                }
                require(lastSeen && t.displayAt(5000).source.isEmpty(), "Respect the last cue and track end");
            }
            require(blanks == 0 && replays == 0, "Unexpected blank frames: " + blanks + ", stale frames: " + replays);
            require(t.displayAt(3000).source.equals("Long"), "A seek restores the actual active cue");
            require(t.displayAt(1000).source.isEmpty(), "Do not invent a previous line on seek into a gap");
            require(t.displayAt(1950).source.equals("Next") && t.displayAt(2020).source.equals("Long")
                    && t.displayAt(1990).source.equals("Long"), "Small clock jitter must not flip the line back");
            require(t.displayAt(1700).source.equals("Next"), "A real rewind must change the line");
        }
    }

    private static void reviewChecks(File cache, TranslationSettings settings) throws Exception {
        List<CaptionCue> lines = Arrays.asList(new CaptionCue(0, 1200, "first"),
                new CaptionCue(1200, 2500, "second"), new CaptionCue(2500, 4000, "third"));
        File audit = new File(cache, "evidence");
        CaptionAudit.use(audit);
        previewBatches.clear();
        partialPreview = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("proof", "manual", lines, settings);
            t.resumeReview();
            waitFor(t, 0, f -> f.translatedCount == 3);
            require(previewBatches.equals(Arrays.asList("first/3", "second/1")), "Repair only missing preview row");
            require(t.persistentNotice().isEmpty(), "Transient failures are silent");
            require(repairing.await(5, TimeUnit.SECONDS), "Proofreader runs independently of display ticks");
            require(t.update(0).translation.equals("译 first") && t.update(1200).translation.equals("译 second")
                    && t.update(2600).translation.equals("译 third"), "No early replacement");
            require(!t.takeCompletion(), "No success for partial response");
            require(proofBatches.equals(Arrays.asList("first/3", "second/1")), "Proofreader keeps correct IDs");
            require(t.displayAt(1500).translation.equals("译 second"), "Preview visible before completion");
            allowRepair.countDown();
            waitFor(t, 1200, f -> f.translation.equals("精 second"));
            for (long at : new long[]{1500,1500,1550,1710,2499})
                require(t.displayAt(at).translation.equals("译 second"), "Keep current preview even when proof changed");
            require(t.displayAt(2500).translation.equals("精 third"), "Active proof begins at next cue");
            require(t.displayAt(1299).translation.equals("精 second"), "Seek back uses completed proof");
            require(t.takeCompletion() && !t.takeCompletion(), "Exactly one notification");
            require(t.update(0).translation.equals("精 first") && t.update(2600).translation.equals("精 third"),
                    "All positions switch together");
            int total = requests.get();
            t.clear();
            t.setTrack("proof", "manual", lines, settings);
            t.resumeReview();
            waitFor(t, 0, f -> f.translation.equals("精 first"));
            require(!t.takeCompletion() && total == requests.get(), "Cached proof needs no retry or notification");
        }

        File[] records = audit.listFiles();
        require(records != null && records.length == 2, "Only two faulty replies are logged");
        boolean previewSeen = false, reviewed = false;
        for (File record : records) {
            String raw = new String(java.nio.file.Files.readAllBytes(record.toPath()), StandardCharsets.UTF_8);
            require(!raw.contains("test-key") && !raw.contains("Authorization"), "No auth in evidence");
            JSONObject issue = new JSONObject(raw);
            require(issue.getString("reason").equals("missing_1"), "Exact missing ID recorded");
            require(issue.getJSONArray("source").length() == 3, "Failure includes all sources");
            require(issue.getString("requestBody").contains("second"), "Complete request included");
            if (issue.getString("stage").equals("review")) {
                require(issue.getString("responseBody").equals(brokenReply), "Unmodified provider envelope");
                reviewed = true;
            } else previewSeen = true;
        }
        require(reviewed && previewSeen, "Both channels traced");
        CaptionAudit.use(null);
        List<CaptionCue> joinable = Arrays.asList(new CaptionCue(0, 1100, "He was here"),
                new CaptionCue(1300, 2300, "yesterday."), new CaptionCue(3600, 4600, "Really?"));
        join = true;
        try (CaptionTranslator t = new CaptionTranslator(cache)) {
            t.setTrack("join", "asr", joinable, settings);
            t.resumeReview();
            waitFor(t, 0, f -> f.translation.equals("他昨天来过。"));
            for (long at : new long[]{1600,1200,25}) {
                CaptionTranslator.Frame frame = t.update(at);
                require(frame.translation.equals("他昨天来过。") && frame.source.equals("He was here yesterday."),
                        "A merged cue covers both source intervals and the short pause");
            }
            require(t.update(2300).translation.isEmpty() && t.update(3600).translation.equals("真的吗？"),
                    "Boundary and subsequent sentence preserved");
            int total = requests.get();
            t.setTrack("join", "asr", joinable, settings);
            t.resumeReview();
            waitFor(t, 1200, f -> f.translation.equals("他昨天来过。"));
            require(t.update(100).source.equals("He was here yesterday.") && requests.get() == total, "Merged cache playback");
            List<CaptionCue> changed = new ArrayList<>(joinable);
            changed.set(1, new CaptionCue(1300,2300,"today."));
            CaptionCache edited = CaptionCache.open(cache,"join","asr/proof-v2",settings,changed);
            String[] reused = edited.read(3);
            require(reused[0] == null && reused[1] == null && "真的吗？".equals(reused[2]), "Edited phrase invalidates only its group");
        }
        join = false;
        System.out.println("Exact response evidence, no credentials and bilingual joined timelines passed.");
        CaptionRefiner queue = CaptionRefiner.SHARED;
        queue.reset();
        CaptionRefiner.Job skip = queue.focus(cache, "short", "manual", lines, settings);
        queue.leave(skip);
        require(queue.size() == 0 && skip.cancelled, "Skip abandoned opens");
        List<CaptionRefiner.Job> history = new ArrayList<>();
        for (int i = 0; i < 6; i++) {
            CaptionRefiner.Job job = queue.focus(cache, "history-" + i, "manual", lines, settings);
            history.add(job);
            queue.leave(job, CaptionRefiner.now() + CaptionRefiner.KEEP_AFTER_MS + 100);
            require(queue.size() <= 5, "Never exceed five jobs");
        }
        require(history.get(0).cancelled && !history.get(1).cancelled && queue.size() == 5, "Evict least recent");
        CaptionRefiner.Job resumed = queue.focus(cache, "history-1", "manual", lines, settings);
        require(resumed == history.get(1) && queue.size() == 5, "Reopen a retained item in place");
        queue.leave(resumed);
        queue.focus(cache, "newest", "manual", lines, settings);
        require(!resumed.cancelled && history.get(2).cancelled, "Promote reopened job ahead of older work");
        queue.reset();
        require(queue.size() == 0 && resumed.cancelled, "Clear jobs on settings change");
        System.out.println("Preview repair, atomic proof swap, cache replay, five-job limit and promotion passed.");
    }
}
