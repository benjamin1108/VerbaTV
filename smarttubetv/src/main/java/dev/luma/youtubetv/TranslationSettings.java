package dev.luma.youtubetv;

import android.content.Context;
import dev.luma.tv.drive.DeviceVault;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.EnumMap;
import java.util.Locale;
import java.util.Map;
import javax.net.ssl.HttpsURLConnection;

public final class TranslationSettings {
    public static final String BILINGUAL = "bilingual";
    public static final String TRANSLATION = "translation";
    public static final String OFF = "off";
    private static final String DEFAULT_LANGUAGE = "简体中文";
    private static final String LEGACY = "youtube.translation.settings.v1";
    private static final String PREFIX = "youtube.translation.profile.v2.";

    public enum Provider {
        DASHSCOPE_CN("百炼 · 北京", "https://dashscope.aliyuncs.com/compatible-mode/v1"),
        DASHSCOPE_INTL("百炼 · 新加坡", "https://dashscope-intl.aliyuncs.com/compatible-mode/v1"),
        GEMINI("Gemini", "https://generativelanguage.googleapis.com/v1beta");

        public final String label;
        final String base;

        Provider(String label, String base) {
            this.label = label;
            this.base = base;
        }

        static Provider fromLegacy(String value) {
            String base = clean(value);
            while (base.endsWith("/")) base = base.substring(0, base.length() - 1);
            for (Provider p : values()) {
                String oldBase = p == GEMINI ? p.base + "/openai" : p.base;
                if (base.equals(oldBase) || base.equals(oldBase + "/chat/completions")) return p;
            }
            return null;
        }
    }

    public final Provider provider;
    public final String endpoint;
    public final String apiKey;
    public final String model;
    public final String targetLanguage;
    public final String mode;
    public final boolean reviewEnabled;
    public final String accountId;
    private static volatile long savedRevision;
    final long revision = savedRevision;

    boolean superseded() { return revision != savedRevision; }

    // Kept for the standalone compatible-transport tests and legacy callers. Custom endpoints are never persisted.
    TranslationSettings(String endpoint, String apiKey, String model, String targetLanguage, String mode) {
        this(endpoint, apiKey, model, targetLanguage, mode, false);
    }

    TranslationSettings(String endpoint, String apiKey, String model, String targetLanguage, String mode, boolean reviewEnabled) {
        this(null, null, endpoint, apiKey, model, targetLanguage, mode, reviewEnabled);
    }

    private TranslationSettings(String accountId, Provider provider, String endpoint, String apiKey,
                                String model, String language, String mode, boolean reviewEnabled) {
        this.reviewEnabled = reviewEnabled;
        this.accountId = accountId;
        this.provider = provider;
        this.endpoint = provider == null ? clean(endpoint) : provider.base;
        this.apiKey = clean(apiKey);
        this.model = this.apiKey.isEmpty() ? "" : clean(model);
        this.targetLanguage = clean(language);
        this.mode = BILINGUAL.equals(mode) || TRANSLATION.equals(mode) ? mode : OFF;
    }

    TranslationSettings withKey(String key) {
        return new TranslationSettings(accountId, provider, endpoint, key, apiKey.equals(key) ? model : "", targetLanguage, mode, reviewEnabled);
    }

    public static TranslationSettings defaults() {
        return new TranslationSettings(null, Provider.DASHSCOPE_CN, null, "", "", DEFAULT_LANGUAGE, BILINGUAL, false);
    }

    static final class Identity {
        final String label;
        final String id;
        final boolean allowLegacy;

        private Identity(String label, String key, boolean allowLegacy) {
            this.label = label;
            this.allowLegacy = allowLegacy;
            try {
                byte[] digest = MessageDigest.getInstance("SHA-256").digest(key.getBytes(StandardCharsets.UTF_8));
                StringBuilder result = new StringBuilder(64);
                for (byte b : digest) result.append(Character.forDigit((b >> 4) & 15, 16))
                        .append(Character.forDigit(b & 15, 16));
                this.id = result.toString();
            } catch (NoSuchAlgorithmException impossible) {
                throw new AssertionError(impossible);
            }
        }

        static Identity guest(boolean noSavedAccounts) {
            return new Identity("访客", "guest", noSavedAccounts);
        }

        static Identity signed(String name, String byline, String page, String channel) throws IOException {
            return signed(name, byline, page, channel, null);
        }

        static Identity signed(String name, String byline, String page, String channel, String fallbackKey) throws IOException {
            String email = clean(byline).toLowerCase(Locale.ROOT);
            String handle = clean(channel).toLowerCase(Locale.ROOT);
            String pageId = clean(page);
            String fallback = clean(fallbackKey);
            String key;
            if (!pageId.isEmpty()) key = "page:" + pageId;
            else if (email.indexOf('@') > 0) key = "email:" + email;
            else if (handle.startsWith("@") && handle.length() > 1) key = "channel:" + handle;
            else if (email.startsWith("@") && email.length() > 1) key = "channel:" + email;
            else if (!fallback.isEmpty()) key = "account:" + fallback;
            else throw new IOException("账号标识尚未就绪，请稍后再试。");
            return new Identity(clean(name).isEmpty() ? "YouTube 账号" : clean(name), key, false);
        }
    }

    /** One encrypted record per account. Switching providers keeps the other keys in their own slots. */
    public static final class Profile {
        public final String accountLabel;
        public final String accountId;
        private Provider selected = Provider.DASHSCOPE_CN;
        private String language = DEFAULT_LANGUAGE;
        private String mode = BILINGUAL;
        private boolean reviewEnabled;
        private final Map<Provider, TranslationSettings> slots = new EnumMap<>(Provider.class);

        Profile(Identity identity) {
            accountLabel = identity.label;
            accountId = identity.id;
        }

        public TranslationSettings active() { return get(selected); }

        public TranslationSettings get(Provider p) {
            TranslationSettings value = slots.get(p);
            return new TranslationSettings(accountId, p, null, value == null ? "" : value.apiKey,
                    value == null ? "" : value.model, language, mode, reviewEnabled);
        }

        public void put(Provider p, String key, String model) {
            if (clean(key).isEmpty()) slots.remove(p);
            else slots.put(p, new TranslationSettings(accountId, p, null, key, model, language, mode, reviewEnabled));
        }

        private void restore(String raw) throws IOException {
            try {
                JSONObject record = new JSONObject(raw);
                if (!accountId.equals(record.getString("account"))) throw new IOException("字幕设置与账号不匹配。");
                selected = Provider.valueOf(record.getString("selected"));
                language = record.getString("language");
                mode = record.getString("mode");
                reviewEnabled = record.optBoolean("reviewEnabled", false);
                JSONObject services = record.getJSONObject("services");
                for (Provider p : Provider.values()) {
                    JSONObject slot = services.optJSONObject(p.name());
                    if (slot != null) put(p, slot.getString("key"), slot.getString("model"));
                }
            } catch (JSONException | IllegalArgumentException e) {
                throw new IOException("无法读取当前账号的字幕设置。");
            }
        }

        private String serialize(Provider p, String language, String mode, boolean review) throws IOException {
            if (p == null || clean(language).isEmpty() || language.length() > 96)
                throw new IOException("请选择翻译服务和语言。");
            if (!(OFF.equals(mode) || BILINGUAL.equals(mode) || TRANSLATION.equals(mode)))
                throw new IOException("请选择字幕显示方式。");
            try {
                JSONObject services = new JSONObject();
                for (Map.Entry<Provider, TranslationSettings> slot : slots.entrySet()) {
                    TranslationSettings value = slot.getValue();
                    value.validateKey();
                    if (!value.model.isEmpty()) value.validateModel();
                    services.put(slot.getKey().name(), new JSONObject().put("key", value.apiKey).put("model", value.model));
                }
                return new JSONObject().put("account", accountId).put("selected", p.name())
                        .put("language", clean(language)).put("mode", mode).put("reviewEnabled", review).put("services", services).toString();
            } catch (JSONException impossible) {
                throw new IOException("无法保存翻译设置。");
            }
        }

        public void save(Context context, Provider p, String language, String mode) throws IOException {
            save(context, p, language, mode, reviewEnabled);
        }

        public void save(Context context, Provider p, String language, String mode, boolean review) throws IOException {
            String value = serialize(p, language, mode, review);
            synchronized (TranslationSettings.class) {
                requireAccount(accountId);
                DeviceVault.write(context, PREFIX + accountId, value);
                savedRevision++;
            }
            this.selected = p;
            this.language = clean(language);
            this.mode = mode;
            this.reviewEnabled = review;
        }

        // v1 had no owner. Never attach an old device credential to a signed-in YouTube account.
        private boolean importGuest(String raw) {
            if (raw == null) return false;
            try {
                JSONObject old = new JSONObject(raw);
                Provider p = Provider.fromLegacy(old.optString("endpoint"));
                String key = old.optString("apiKey", "");
                if (p == null || clean(key).isEmpty()) return false;
                String lang = clean(old.optString("targetLanguage"));
                TranslationSettings oldSettings = new TranslationSettings(accountId, p, null, key, "", lang, OFF, false);
                oldSettings.validateKey();
                selected = p;
                if (!lang.isEmpty() && lang.length() <= 96) language = lang;
                mode = OFF;
                // Only a live selection may reactivate the migrated service. Keep manual v1 model IDs out.
                put(p, key, "");
                return true;
            } catch (JSONException | IOException invalidLegacyRecord) {
                return false;
            }
        }
    }

    public static String accountId(Context context) throws IOException {
        return TranslationAccount.current().id;
    }

    private static void requireAccount(String id) throws IOException {
        if (id != null && !id.equals(TranslationAccount.current().id))
            throw new AccountChanged();
    }

    static final class AccountChanged extends IOException {
        AccountChanged() { super("账号已切换，请重新打开字幕设置。"); }
    }

    void requireCurrent() throws IOException { requireAccount(accountId); }

    public static synchronized Profile profile(Context context) throws IOException {
        Identity owner = TranslationAccount.current();
        Profile result = new Profile(owner);
        String raw = DeviceVault.read(context, PREFIX + owner.id);
        if (raw != null) result.restore(raw);
        else if (owner.allowLegacy && result.importGuest(DeviceVault.read(context, LEGACY))) {
            result.save(context, result.selected, result.language, result.mode);
            DeviceVault.write(context, LEGACY, null);
        }
        requireAccount(owner.id);
        return result;
    }

    public static TranslationSettings load(Context context) throws IOException {
        return profile(context).active();
    }

    public boolean isConfigured() {
        if (apiKey.isEmpty() || targetLanguage.isEmpty() || targetLanguage.length() > 96) return false;
        try {
            validateModel();
            validateKey();
            completionUrl();
            return true;
        } catch (IOException e) { return false; }
    }

    void validateKey() throws IOException {
        if (apiKey.isEmpty()) throw new IOException("请先填写 API 密钥。");
        if (apiKey.length() > 4096) throw new IOException("API 密钥过长。");
        for (int i = 0; i < apiKey.length(); i++) {
            if (apiKey.charAt(i) < 33 || apiKey.charAt(i) > 126)
                throw new IOException("API 密钥含有空格或无效字符。");
        }
    }

    void validateModel() throws IOException {
        if (!validModel(model, provider)) throw new IOException("请从实时列表中选择模型。");
    }

    static boolean validModel(String id, Provider p) {
        if (id == null || id.isEmpty() || id.length() > 256) return false;
        if (p == Provider.GEMINI) return id.matches("[a-zA-Z0-9][a-zA-Z0-9._-]*");
        for (int i = 0; i < id.length(); i++) if (Character.isISOControl(id.charAt(i))) return false;
        return true;
    }

    void authorize(HttpsURLConnection call) throws IOException {
        validateKey();
        if (provider != null) {
            URL target = call.getURL();
            if (!"https".equals(target.getProtocol()) || !new URL(provider.base).getAuthority().equals(target.getAuthority()))
                throw new IOException("服务地址与当前凭证不匹配。");
        }
        requireCurrent();
        if (provider == Provider.GEMINI) call.setRequestProperty("x-goog-api-key", apiKey);
        else call.setRequestProperty("Authorization", "Bearer " + apiKey);
    }

    URL completionUrl() throws IOException {
        if (provider == Provider.GEMINI) {
            validateModel();
            return new URL(endpoint + "/models/" + model + ":streamGenerateContent?alt=sse");
        }
        if (provider != null) return new URL(endpoint + "/chat/completions");
        try {
            URI uri = new URI(endpoint);
            if (!"https".equalsIgnoreCase(uri.getScheme()) || uri.getHost() == null
                    || uri.getRawUserInfo() != null || uri.getRawQuery() != null || uri.getRawFragment() != null
                    || uri.getPort() > 65535 || uri.getPort() == 0 || endpoint.length() > 2048) {
                throw new IOException("请输入 HTTPS 接口地址，地址中不能包含凭据、参数或片段。");
            }
            String path = uri.getRawPath();
            while (path.endsWith("/")) path = path.substring(0, path.length() - 1);
            if (path.isEmpty()) path = "/v1";
            if (!path.endsWith("/chat/completions")) path += "/chat/completions";
            return new URL("https://" + uri.getRawAuthority() + path);
        } catch (URISyntaxException e) {
            throw new IOException("请输入有效的 HTTPS 接口地址。");
        }
    }

    private static String clean(String value) {
        return value == null ? "" : value.trim();
    }
}
