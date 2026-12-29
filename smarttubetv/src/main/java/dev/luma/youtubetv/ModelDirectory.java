package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.net.URLEncoder;
import java.net.SocketTimeoutException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;
import javax.net.ssl.HttpsURLConnection;

/** A user-initiated, uncached discovery, including subsequent pages. Owned by one dialog. */
final class ModelDirectory {
    private static final int MAX_BYTES = 1024 * 1024;
    private static final int MAX_PAGES = 64;
    // Some catalogs advertise generateContent for speech/image output and provide no modality field.
    private static final Pattern NON_CHAT = Pattern.compile(
            "(^|[-_.])(embedding[s]?|rerank|asr|tts|audio|speech|realtime|image|video|live)([-_.]|$)",
            Pattern.CASE_INSENSITIVE);
    private HttpsURLConnection active;
    private boolean canceled;

    // The UI displays exception messages. Only pass through locally written messages, never raw
    // transport exceptions, response bodies, headers or pagination tokens.
    static final class CredentialsRejected extends IOException {
        CredentialsRejected() { super("无法访问模型，请检查 API 密钥、地域和权限。"); }
    }

    private static final class DirectoryError extends IOException {
        DirectoryError(String message) { super(message); }
    }

    String[] fetch(TranslationSettings draft) throws IOException {
        List<ModelInfo> items = discover(draft);
        String[] ids = new String[items.size()];
        for (int i = 0; i < items.size(); i++) ids[i] = items.get(i).id;
        return ids;
    }

    List<ModelInfo> discover(TranslationSettings draft) throws IOException {
        draft.validateKey();
        draft.requireCurrent();
        Catalog catalog = new Catalog(draft.provider);
        try {
            if (draft.provider == TranslationSettings.Provider.GEMINI) {
                gemini(draft, catalog);
            } else if (draft.provider != null) {
                dashScope(draft, catalog);
            } else {
                compatible(get(new URL(draft.completionUrl(), "../models"), draft, false), catalog);
            }
        } catch (JSONException e) {
            throw new IOException("服务返回了无法读取的模型列表。");
        } catch (DirectoryError | CredentialsRejected | TranslationSettings.AccountChanged e) {
            throw e;
        } catch (SocketTimeoutException e) {
            throw new IOException("获取模型超时，请检查网络后重试。");
        } catch (IOException e) {
            checkCanceled();
            throw new IOException("无法连接模型服务，请检查网络后重试。");
        }
        checkCanceled();
        draft.requireCurrent();
        return catalog.sorted(draft.model);
    }

    private void gemini(TranslationSettings draft, Catalog catalog) throws IOException, JSONException {
        Set<String> seen = new HashSet<>();
        String token = "";
        for (int page = 1; page <= MAX_PAGES; page++) {
            String query = "?pageSize=100" + (token.isEmpty() ? "" : "&pageToken=" + URLEncoder.encode(token, "UTF-8"));
            JSONObject response = get(new URL(draft.endpoint + "/models" + query), draft, false);
            JSONArray rows = response.getJSONArray("models");
            for (int i = 0; i < rows.length(); i++) {
                JSONObject row = rows.optJSONObject(i);
                if (row == null || !contains(row.optJSONArray("supportedGenerationMethods"), "generateContent")) continue;
                String name = row.optString("name", "");
                if (!name.startsWith("models/")) continue;
                String id = name.substring("models/".length());
                JSONArray output = row.optJSONArray("outputModalities");
                if (output == null ? NON_CHAT.matcher(id).find() : !contains(output, "text")) continue;
                if (TranslationSettings.validModel(id, draft.provider)) catalog.add(id, "", row);
            }
            if (response.isNull("nextPageToken")) return;
            token = response.getString("nextPageToken");
            if (token.isEmpty()) return;
            if (token.length() > 8192 || !seen.add(token)) break;
        }
        throw new DirectoryError("Gemini 模型列表分页异常，请稍后重试。");
    }

    private void dashScope(TranslationSettings draft, Catalog catalog) throws IOException, JSONException {
        int received = 0;
        for (int page = 1; page <= MAX_PAGES; page++) {
            URL url = new URL(new URL(draft.endpoint), "/api/v1/models?capabilities=TG&page_size=50&page_no=" + page);
            JSONObject response = get(url, draft, page == 1);
            if (response == null) {
                // Older regional gateways may expose only the compatible list on the same authority.
                compatible(get(new URL(draft.endpoint + "/models"), draft, false), catalog);
                return;
            }
            if (!response.optBoolean("success", true)) throw new DirectoryError("百炼暂时无法返回模型，请检查密钥所属地域。");
            JSONObject output = response.getJSONObject("output");
            if (output.optInt("page_no", page) != page) break;
            JSONArray rows = output.getJSONArray("models");
            for (int i = 0; i < rows.length(); i++) {
                JSONObject row = rows.optJSONObject(i);
                if (row == null) continue;
                if (row.has("capabilities") && !contains(row.optJSONArray("capabilities"), "TG")) continue;
                JSONObject meta = row.optJSONObject("inference_metadata");
                if (meta != null && (!allowsText(meta, "request_modality") || !allowsText(meta, "response_modality"))) continue;
                catalog.add(row.opt("model"), row.optString("published_time", ""), row);
            }
            received += rows.length();
            if (received >= output.getInt("total")) return;
            if (rows.length() == 0) break;
        }
        throw new DirectoryError("百炼模型列表分页异常，请稍后重试。");
    }

    private static boolean allowsText(JSONObject meta, String field) {
        return meta.isNull(field) || contains(meta.optJSONArray(field), "Text");
    }

    private static boolean contains(JSONArray values, String expected) {
        if (values == null) return false;
        for (int i = 0; i < values.length(); i++) if (expected.equalsIgnoreCase(values.optString(i))) return true;
        return false;
    }

    private static void compatible(JSONObject response, Catalog catalog) throws JSONException {
        JSONArray rows = response.getJSONArray("data");
        for (int i = 0; i < rows.length(); i++) {
            JSONObject row = rows.optJSONObject(i);
            if (row == null || NON_CHAT.matcher(row.optString("id")).find()) continue;
            long created = row.optLong("created", 0);
            catalog.add(row.opt("id"), created > 0 ? String.format(Locale.ROOT, "%019d", created) : "", row);
        }
    }

    private static final class Catalog {
        private final Map<String, String> dates = new LinkedHashMap<>();

        private final Map<String, ModelInfo> items = new LinkedHashMap<>();
        private final TranslationSettings.Provider provider;
        Catalog(TranslationSettings.Provider provider) { this.provider = provider; }

        void add(Object id, String date, JSONObject row) {
            if (!(id instanceof String)) return;
            String value = ((String) id).trim();
            if (TranslationSettings.validModel(value, provider) && !dates.containsKey(value)) {
                dates.put(value, date);
                items.put(value, ModelInfo.of(provider, value, row));
            }
        }

        List<ModelInfo> sorted(String current) throws IOException {
            if (dates.isEmpty()) throw new IOException("当前密钥没有可用于字幕的文本模型。");
            List<String> ids = new ArrayList<>(dates.keySet());
            // Stable sort keeps the provider's order when it has no release dates.
            Collections.sort(ids, (a, b) -> dates.get(b).compareTo(dates.get(a)));
            if (ids.remove(current)) ids.add(0, current);
            List<ModelInfo> results = new ArrayList<>();
            for (String id : ids) results.add(items.get(id));
            return results;
        }
    }

    private JSONObject get(URL endpoint, TranslationSettings draft, boolean allowMissing) throws IOException, JSONException {
        checkCanceled();
        draft.requireCurrent();
        HttpsURLConnection call = (HttpsURLConnection) endpoint.openConnection();
        try {
            synchronized (this) {
                checkCanceled();
                active = call;
            }
            call.setConnectTimeout(8000);
            call.setReadTimeout(10000);
            call.setInstanceFollowRedirects(false);
            call.setUseCaches(false);
            call.setRequestProperty("Accept", "application/json");
            draft.authorize(call);
            int status = call.getResponseCode();
            if (allowMissing && (status == 404 || status == 405)) return null;
            if (status == 400 || status == 401 || status == 403)
                throw new CredentialsRejected();
            if (status == 429) throw new DirectoryError("请求过于频繁，请稍后刷新。");
            if (status < 200 || status >= 300) throw new DirectoryError("服务未提供模型列表（HTTP " + status + "）。");
            try (InputStream in = call.getInputStream()) {
                ByteArrayOutputStream data = new ByteArrayOutputStream();
                byte[] buffer = new byte[4096];
                for (int count; (count = in.read(buffer)) != -1;) {
                    checkCanceled();
                    if (count + data.size() > MAX_BYTES) throw new DirectoryError("服务返回的模型列表过大。");
                    data.write(buffer, 0, count);
                }
                return new JSONObject(data.toString("UTF-8"));
            }
        } finally {
            synchronized (this) { active = null; }
            call.disconnect();
        }
    }

    private synchronized void checkCanceled() throws IOException {
        if (canceled || Thread.currentThread().isInterrupted()) throw new IOException("请求已取消。");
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
