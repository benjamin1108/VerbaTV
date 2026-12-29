package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.util.LinkedHashSet;
import javax.net.ssl.HttpsURLConnection;

/** One user-initiated model list request, canceled when its dialog closes. */
final class ModelDirectory {
    private static final int MAX_BYTES = 1024 * 1024;
    private HttpsURLConnection active;
    private boolean canceled;

    String[] fetch(TranslationSettings draft) throws IOException {
        URL endpoint = new URL(draft.completionUrl(), "../models");
        draft.validateKey();
        if (draft.apiKey.isEmpty()) throw new IOException("请先填写 API 密钥，再从服务获取模型。");
        HttpsURLConnection call = (HttpsURLConnection) endpoint.openConnection();
        synchronized (this) {
            if (canceled) throw new IOException("请求已取消。");
            active = call;
        }
        try {
            call.setConnectTimeout(8000);
            call.setReadTimeout(10000);
            call.setInstanceFollowRedirects(false);
            call.setUseCaches(false);
            call.setRequestProperty("Authorization", "Bearer " + draft.apiKey);
            call.setRequestProperty("Accept", "application/json");
            int status = call.getResponseCode();
            if (status == 401 || status == 403) throw new IOException("服务拒绝访问模型列表，请检查 API 密钥。");
            if (status < 200 || status >= 300) throw new IOException("服务未提供模型列表（HTTP " + status + "）。");
            try (InputStream in = call.getInputStream()) {
                ByteArrayOutputStream data = new ByteArrayOutputStream();
                byte[] buffer = new byte[4096];
                for (int count; (count = in.read(buffer)) != -1;) {
                    if (count + data.size() > MAX_BYTES) throw new IOException("服务返回的模型列表过大。");
                    data.write(buffer, 0, count);
                }
                return names(new String(data.toByteArray(), StandardCharsets.UTF_8), draft.model);
            }
        } finally {
            synchronized (this) { active = null; }
            call.disconnect();
        }
    }

    static String[] names(String raw, String current) throws IOException {
        LinkedHashSet<String> choices = new LinkedHashSet<>();
        if (!current.isEmpty()) choices.add(current);
        boolean receivedId = false;
        try {
            JSONArray rows = new JSONObject(raw).getJSONArray("data");
            for (int i = 0; i < rows.length() && choices.size() < 512; i++) {
                JSONObject item = rows.optJSONObject(i);
                Object value = item == null ? null : item.opt("id");
                if (!(value instanceof String)) continue;
                String id = ((String) value).trim();
                if (id.isEmpty() || id.length() > 256 || id.indexOf('\n') >= 0 || id.indexOf('\r') >= 0) continue;
                choices.add(id);
                receivedId = true;
            }
        } catch (JSONException e) {
            throw new IOException("服务返回了无法读取的模型列表。");
        }
        if (!receivedId) throw new IOException("服务没有返回可选的模型 ID。");
        return choices.toArray(new String[0]);
    }

    void cancel() {
        HttpsURLConnection call;
        synchronized (this) {
            canceled = true;
            call = active;
        }
        if (call != null) call.disconnect();
    }
}
