package dev.luma.youtubetv;

import android.content.Context;
import dev.luma.tv.drive.DeviceVault;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URL;

public final class TranslationSettings {
    public static final String BILINGUAL = "bilingual";
    public static final String TRANSLATION = "translation";
    public static final String OFF = "off";
    private static final String RECORD = "youtube.translation.settings.v1";

    public final String endpoint;
    public final String apiKey;
    public final String model;
    public final String targetLanguage;
    public final String mode;

    public TranslationSettings(String endpoint, String apiKey, String model, String targetLanguage, String mode) {
        this.endpoint = clean(endpoint);
        this.apiKey = clean(apiKey);
        this.model = clean(model);
        this.targetLanguage = clean(targetLanguage);
        this.mode = BILINGUAL.equals(mode) || TRANSLATION.equals(mode) ? mode : OFF;
    }

    public static TranslationSettings defaults() {
        return new TranslationSettings("https://api.openai.com/v1", "", "gpt-4o-mini", "简体中文", BILINGUAL);
    }

    public static TranslationSettings load(Context context) throws IOException {
        String record = DeviceVault.read(context, RECORD);
        if (record == null) return defaults();
        try {
            JSONObject fields = new JSONObject(record);
            return new TranslationSettings(fields.getString("endpoint"), fields.getString("apiKey"),
                    fields.getString("model"), fields.getString("targetLanguage"), fields.getString("mode"));
        } catch (JSONException e) {
            throw new IOException("翻译设置无法读取，请重新保存。", e);
        }
    }

    public void save(Context context) throws IOException {
        validate();
        try {
            JSONObject fields = new JSONObject().put("endpoint", endpoint).put("apiKey", apiKey)
                    .put("model", model).put("targetLanguage", targetLanguage).put("mode", mode);
            DeviceVault.write(context, RECORD, fields.toString());
        } catch (JSONException e) {
            throw new IOException("无法保存翻译设置。", e);
        }
    }

    public boolean isConfigured() {
        if (apiKey.isEmpty()) return false;
        try {
            validate();
            return true;
        } catch (IOException e) {
            return false;
        }
    }

    private void validate() throws IOException {
        completionUrl();
        if (model.isEmpty() || model.length() > 256) throw new IOException("请输入有效的模型名称。");
        if (targetLanguage.isEmpty() || targetLanguage.length() > 96) throw new IOException("请选择翻译语言。");
        validateKey();
    }

    void validateKey() throws IOException {
        if (apiKey.length() > 4096) throw new IOException("API 密钥过长。");
        for (int i = 0; i < apiKey.length(); i++) {
            if (apiKey.charAt(i) < 33 || apiKey.charAt(i) > 126) {
                throw new IOException("API 密钥含有空格或无效字符。");
            }
        }
    }

    URL completionUrl() throws IOException {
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
