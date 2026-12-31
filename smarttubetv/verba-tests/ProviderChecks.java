package dev.luma.youtubetv;

import dev.luma.tv.drive.DeviceVault;
import dev.luma.youtubetv.TranslationSettings.Identity;
import dev.luma.youtubetv.TranslationSettings.Profile;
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
import java.util.ArrayDeque;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.List;
import java.util.Queue;
import javax.net.ssl.HttpsURLConnection;
import static dev.luma.youtubetv.TranslationSettings.Provider.*;
import static dev.luma.youtubetv.TranslationSettings.BILINGUAL;

/** Fake HTTPS, in-memory storage and synthetic identities only. This JVM never opens a socket. */
public final class ProviderChecks {
    private static final Queue<String> responses = new ArrayDeque<>();
    private static final List<Reply> calls = new ArrayList<>();
    private static Identity switchOnRead;

    private static final class Reply extends HttpsURLConnection {
        final ByteArrayOutputStream request = new ByteArrayOutputStream();
        final String response;
        boolean closed;
        Reply(URL url) {
            super(url);
            response = responses.remove();
            calls.add(this);
        }
        public void connect() { }
        public void disconnect() { closed = true; }
        public boolean usingProxy() { return false; }
        public int getResponseCode() throws IOException {
            if ("fail".equals(response)) throw new IOException("fixture-g");
            return response.startsWith("{") || response.startsWith("data:") ? 200 : Integer.parseInt(response);
        }
        public InputStream getInputStream() {
            if (switchOnRead != null) {
                TranslationAccount.selected = switchOnRead;
                switchOnRead = null;
            }
            return new ByteArrayInputStream(response.getBytes(StandardCharsets.UTF_8));
        }
        public OutputStream getOutputStream() { return request; }
        public String getCipherSuite() { return "fixture"; }
        public Certificate[] getLocalCertificates() { return null; }
        public Certificate[] getServerCertificates() { return null; }
        JSONObject body() throws Exception { return new JSONObject(request.toString("UTF-8")); }
    }

    private static void check(boolean value, String what) {
        if (!value) throw new AssertionError(what);
    }

    private interface Action { void run() throws Exception; }

    private static void denied(Action action) throws Exception {
        try {
            action.run();
            throw new AssertionError("Expected rejection");
        } catch (IOException expected) {
            check(!expected.getMessage().contains("fixture-"), "credential in error");
        }
    }

    private static Reply last() { return calls.get(calls.size() - 1); }

    private static void profiles() throws Exception {
        Identity owner = Identity.signed("Identical display", "One@example.invalid", null, null);
        Identity brand = Identity.signed("Identical display", "one@example.invalid", "page-two", null);
        Identity personal = Identity.signed("Personal User", "12 位订阅者", null, null, "datasync:108001||");
        Identity personalRenamed = Identity.signed("New Name", "13 位订阅者", null, null, "datasync:108001||");
        Identity personalOther = Identity.signed("Personal User", "12 位订阅者", null, null, "datasync:108002||");
        check(owner.id.equals(Identity.signed("Renamed", "one@example.invalid", null, null).id), "stable identity");
        check(!owner.id.equals(brand.id), "brand isolation");
        check(personal.id.equals(personalRenamed.id), "personal account without email/handle stays stable");
        check(!personal.id.equals(personalOther.id) && !personal.id.equals(brand.id), "personal fallback isolation");
        denied(() -> Identity.signed("Identical display", null, null, null));
        denied(() -> Identity.signed("Personal User", "12 位订阅者", null, null, "   "));
        String legacy = "youtube.translation.settings.v1";
        JSONObject old = new JSONObject().put("endpoint", "https://unrelated.invalid/v1")
                .put("apiKey", "fixture-legacy").put("model", "manual").put("targetLanguage", "中文");
        DeviceVault.write(null, legacy, old.toString());
        check(TranslationSettings.load(null).apiKey.isEmpty(), "unrelated legacy endpoint ignored");
        old.put("endpoint", DASHSCOPE_INTL.base + "/chat/completions");
        DeviceVault.write(null, legacy, old.toString());
        TranslationAccount.selected = owner;
        Profile p = TranslationSettings.profile(null);
        check(p.active().apiKey.isEmpty() && p.active().mode.equals(BILINGUAL), "no migration to signed accounts");
        p.put(DASHSCOPE_CN, "fixture-cn", "text-a");
        p.put(DASHSCOPE_INTL, "fixture-intl", "text-b");
        p.put(GEMINI, "fixture-g", "text-c");
        check(!p.active().reviewEnabled,"Default to draft only");
        p.save(null, GEMINI, "简体中文", BILINGUAL, true);
        Profile saved = TranslationSettings.profile(null);
        check(saved.active().reviewEnabled && saved.active().provider == GEMINI && saved.active().isConfigured(), "restored active provider");
        check(saved.get(DASHSCOPE_CN).apiKey.equals("fixture-cn") &&
                saved.get(DASHSCOPE_INTL).model.equals("text-b"), "isolated regional slots");
        TranslationAccount.selected = brand;
        check(TranslationSettings.load(null).apiKey.isEmpty() && !TranslationSettings.load(null).reviewEnabled, "another account starts empty");
        denied(() -> saved.save(null, DASHSCOPE_INTL, "English", BILINGUAL));
        denied(() -> new ModelDirectory().fetch(saved.active()));
        denied(() -> one(saved.active()));
        check(calls.isEmpty(), "stale settings never network");
        TranslationAccount.selected = owner;
        saved.put(DASHSCOPE_INTL, "", "");
        saved.save(null, DASHSCOPE_CN, "English", BILINGUAL);
        Profile after = TranslationSettings.profile(null);
        check(after.active().targetLanguage.equals("English") && after.active().model.equals("text-a")
                && after.get(DASHSCOPE_INTL).apiKey.isEmpty() && after.get(GEMINI).apiKey.equals("fixture-g"),
                "clearing one slot preserves the others");
        TranslationAccount.selected = Identity.guest(false);
        check(TranslationSettings.load(null).apiKey.isEmpty(), "signed-out guest with saved accounts has no legacy owner");
        TranslationAccount.selected = Identity.guest(true);
        TranslationSettings migrated = TranslationSettings.load(null);
        check(migrated.provider == DASHSCOPE_INTL && migrated.apiKey.equals("fixture-legacy") &&
                migrated.model.isEmpty() && migrated.mode.equals(TranslationSettings.OFF)
                && DeviceVault.read(null, legacy) == null, "guest migration needs live selection");
        TranslationAccount.selected = owner;
    }

    private static void catalogs(Profile p) throws Exception {
        p.put(DASHSCOPE_INTL, "fixture-intl", "old-removed");
        TranslationSettings intl = p.get(DASHSCOPE_INTL);
        responses.add("{\"success\":true,\"output\":{\"total\":4,\"page_no\":1,\"models\":["
                + "{\"model\":\"early\",\"capabilities\":[\"TG\"],\"published_time\":\"2026-01-01 13:00:00\"},"
                + "{\"model\":\"skip\",\"capabilities\":[\"TTS\"]}]}}");
        responses.add("{\"output\":{\"total\":4,\"page_no\":2,\"models\":["
                + "{\"model\":\"later\",\"published_time\":\"2026-01-20 01:00:00\","
                + "\"inference_metadata\":{\"response_modality\":[\"Text\"]}},"
                + "{\"model\":\"other\",\"inference_metadata\":{\"request_modality\":[\"Image\"]}}]}}");
        check(Arrays.equals(new ModelDirectory().fetch(intl), new String[]{"later","early"}), "DashScope pages, dates and text");
        check(calls.size() == 2 && last().getURL().getHost().equals("dashscope-intl.aliyuncs.com")
                && last().getURL().getFile().contains("/api/v1/models?capabilities=TG")
                && last().getURL().getQuery().contains("page_no=2")
                && "Bearer fixture-intl".equals(last().getRequestProperty("Authorization")), "regional auth and paging");
        responses.add("404");
        responses.add("{\"data\":[{\"id\":\"old\",\"created\":9},{\"id\":\"new\",\"created\":11}]}");
        check(Arrays.equals(new ModelDirectory().fetch(p.get(DASHSCOPE_CN)), new String[]{"new","old"})
                && last().getURL().toString().equals(DASHSCOPE_CN.base + "/models"), "same host compatible discovery");
        TranslationSettings g = p.get(GEMINI);
        String first = "{\"models\":[{\"name\":\"models/fresh\",\"supportedGenerationMethods\":[\"generateContent\"]},"
                + "{\"name\":\"models/skip\",\"supportedGenerationMethods\":[\"embedContent\"]},"
                + "{\"name\":\"models/only-tts\",\"supportedGenerationMethods\":[\"generateContent\"]},"
                + "{\"name\":\"models/../unsafe\",\"supportedGenerationMethods\":[\"generateContent\"]}],"
                + "\"nextPageToken\":\"x/y+&=\"}";
        responses.add(first);
        responses.add("{\"models\":[{\"name\":\"models/text-c\",\"supportedGenerationMethods\":[\"generateContent\"]},"
                + "{\"name\":\"models/fresh\",\"supportedGenerationMethods\":[\"generateContent\"]}]}");
        check(Arrays.equals(new ModelDirectory().fetch(g), new String[]{"text-c","fresh"}), "Gemini text filtering and deduplication");
        check(last().getURL().toString().equals(GEMINI.base + "/models?pageSize=100&pageToken=x%2Fy%2B%26%3D")
                && last().getRequestProperty("Authorization") == null
                && "fixture-g".equals(last().getRequestProperty("x-goog-api-key")), "Gemini opaque token and header");
        responses.add(first);
        responses.add(first);
        denied(() -> new ModelDirectory().fetch(g));
        for (String status : new String[]{"302","401","403","429","fail"}) {
            responses.add(status);
            denied(() -> new ModelDirectory().fetch(intl));
        }
        responses.add("{\"models\":[{\"name\":\"models/gemini-day-one\",\"displayName\":\"Day One\",\"supportedGenerationMethods\":[\"generateContent\"]}]}");
        ModelInfo latest = new ModelDirectory().discover(g).get(0);
        check(latest.title.equals("Day One") && latest.id.equals("gemini-day-one"), "Keep live names and IDs separate");
        ModelDirectory canceled = new ModelDirectory();
        canceled.cancel();
        denied(() -> canceled.fetch(intl));
        p.put(GEMINI, "fixture-g", "../unsafe?access_token");
        check(!p.get(GEMINI).isConfigured(), "path injection blocked");
        p.put(GEMINI, "fixture-g", "text-c");
        responses.add("200");
        Reply wrong = new Reply(new URL(DASHSCOPE_INTL.base + "/models"));
        calls.remove(wrong);
        denied(() -> g.authorize(wrong));
        check(wrong.getRequestProperty("x-goog-api-key") == null, "foreign host refused before setting header");
        denied(() -> p.get(DASHSCOPE_CN).authorize(wrong));
        check(wrong.getRequestProperty("Authorization") == null, "foreign region refused before setting header");
        Identity owner = TranslationAccount.selected;
        switchOnRead = Identity.guest(true);
        responses.add(first);
        denied(() -> new ModelDirectory().fetch(g));
        TranslationAccount.selected = owner;
    }

    private static void cache(File directory, Profile p) throws Exception {
        TranslationSettings a = p.get(DASHSCOPE_CN);
        Profile second = new Profile(Identity.signed("Another", "two@example.invalid", null, null));
        second.put(DASHSCOPE_CN, "fixture-another", a.model);
        // The owner must separate otherwise identical transcript journals.
        List<CaptionCue> cues = Collections.singletonList(new CaptionCue(0, 1000, "source"));
        Profile first = new Profile(TranslationAccount.selected);
        first.put(DASHSCOPE_CN, a.apiKey, a.model);
        CaptionCache mine = CaptionCache.open(directory, "id", "en", first.get(DASHSCOPE_CN), cues);
        mine.append(0, "translated");
        check("translated".equals(mine.read(1)[0]), "journal restored");
        CaptionCache theirs = CaptionCache.open(directory, "id", "en", second.get(DASHSCOPE_CN), cues);
        check(theirs.read(1)[0] == null, "account-isolated cache");
    }

    private static String one(TranslationSettings settings) throws IOException {
        java.util.BitSet ids = new java.util.BitSet();
        ids.set(0);
        String[] text = new String[1];
        new TranslationService().stream(settings, "[0,\"one\"]", ids, 0, (id, value) -> text[id] = value);
        return text[0];
    }

    private static void translate(Profile p) throws Exception {
        String cue = "{\"cues\":[[0,\"译文\"]]}";
        String gemini = "data: " + new JSONObject().put("candidates", new JSONArray().put(new JSONObject()
                .put("finishReason", "STOP")
                .put("content", new JSONObject().put("parts", new JSONArray()
                        .put(new JSONObject().put("thought", true).put("text", "[0,\"hidden\"]"))
                        .put(new JSONObject().put("text", cue)))))) + "\n\n";
        String compatible = "data: " + new JSONObject().put("choices", new JSONArray().put(new JSONObject()
                .put("delta", new JSONObject().put("content", cue)))) + "\n\ndata: [DONE]\n\n";
        responses.add(gemini);
        check(one(p.get(GEMINI)).equals("译文"), "Gemini ignores thought parts");
        check(last().getURL().toString().equals(GEMINI.base + "/models/text-c:streamGenerateContent?alt=sse")
                && last().body().getJSONObject("generationConfig").getString("responseMimeType").equals("application/json")
                && last().body().getJSONArray("contents").length() == 1 && last().body().has("systemInstruction")
                && "fixture-g".equals(last().getRequestProperty("x-goog-api-key")), "streamGenerateContent contract");
        responses.add(compatible);
        check(one(p.get(DASHSCOPE_CN)).equals("译文"), "compatible translation");
        check(last().getURL().toString().equals(DASHSCOPE_CN.base + "/chat/completions")
                && last().body().getString("model").equals("text-a") && last().body().getBoolean("stream")
                && last().body().getJSONArray("messages").length() == 2 && !last().body().getBoolean("enable_thinking")
                && "Bearer fixture-cn".equals(last().getRequestProperty("Authorization")), "chat completion contract");
        responses.add(gemini.replace("STOP", "MAX_TOKENS").replace("译文", ""));
        denied(() -> one(p.get(GEMINI)));
        responses.add(gemini);
        switchOnRead = Identity.guest(true);
        denied(() -> one(p.get(GEMINI)));
    }

    public static void main(String[] args) throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> !"https".equals(protocol) ? null : new URLStreamHandler() {
            @Override protected URLConnection openConnection(URL u) { return new Reply(u); }
        });
        profiles();
        Profile p = TranslationSettings.profile(null);
        cache(new File(args[0], "owner-cache"), p);
        catalogs(p);
        translate(p);
        check(responses.isEmpty(), "all fixtures consumed");
        for (Reply call : calls) {
            check(call.closed && !call.getUseCaches() && !call.getInstanceFollowRedirects(), "transport isolation");
            check(!call.getURL().toString().contains("fixture-") && !call.request.toString("UTF-8").contains("fixture-"),
                    "no secrets in URL or payload");
        }
        System.out.println("Account, migration, key clearing, multi-page model discovery and translation protocol checks passed.");
    }
}
