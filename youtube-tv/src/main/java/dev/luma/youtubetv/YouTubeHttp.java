package dev.luma.youtubetv;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.Map;

final class YouTubeHttp {
    static final class Failure extends IOException {
        public final int status;
        public final JSONObject body;

        Failure(int status, JSONObject body) {
            super("服务返回 HTTP " + status);
            this.status = status;
            this.body = body;
        }
    }

    static JSONObject post(String url, JSONObject body, String bearer) throws IOException {
        return json(request(url, body.toString(), "application/json; charset=utf-8", bearer));
    }

    static JSONObject postForm(String url, Map<String, String> fields) throws IOException {
        StringBuilder encoded = new StringBuilder();
        for (Map.Entry<String, String> field : fields.entrySet()) {
            if (encoded.length() > 0) encoded.append('&');
            encoded.append(URLEncoder.encode(field.getKey(), "UTF-8")).append('=')
                    .append(URLEncoder.encode(field.getValue(), "UTF-8"));
        }
        return json(request(url, encoded.toString(), "application/x-www-form-urlencoded", ""));
    }

    static String getText(String url) throws IOException {
        return request(url, null, "", "");
    }

    static JSONObject getAuthorized(String url, String bearer) throws IOException {
        return json(request(url, null, "", bearer));
    }

    private static String request(String url, String payload, String contentType, String bearer) throws IOException {
        URL endpoint = new URL(url);
        if (!"https".equals(endpoint.getProtocol())) throw new IOException("需要 HTTPS 连接。");
        HttpURLConnection conn = (HttpURLConnection) endpoint.openConnection();
        try {
            conn.setInstanceFollowRedirects(false);
            conn.setConnectTimeout(10000);
            conn.setReadTimeout(15000);
            conn.setRequestProperty("User-Agent", YouTubeGateway.USER_AGENT);
            if (bearer != null && !bearer.isEmpty()) {
                if (!endpoint.getHost().equals("www.youtube.com") && !endpoint.getHost().equals("youtube.googleapis.com"))
                    throw new IOException("无效的授权目标。");
                conn.setRequestProperty("Authorization", "Bearer " + bearer);
            }
            if (payload != null) {
                conn.setRequestMethod("POST");
                conn.setDoOutput(true);
                conn.setRequestProperty("Content-Type", contentType);
                byte[] bytes = payload.getBytes(StandardCharsets.UTF_8);
                conn.setFixedLengthStreamingMode(bytes.length);
                try (OutputStream out = conn.getOutputStream()) { out.write(bytes); }
            }
            int status = conn.getResponseCode();
            if (status < 200 || status >= 300) {
                String message = read(conn.getErrorStream(), 65536);
                JSONObject error;
                try { error = new JSONObject(message); } catch (JSONException ignored) { error = new JSONObject(); }
                throw new Failure(status, error);
            }
            return read(conn.getInputStream(), 12 * 1024 * 1024);
        } finally {
            conn.disconnect();
        }
    }

    private static String read(InputStream stream, int limit) throws IOException {
        if (stream == null) return "";
        try (InputStream in = stream; ByteArrayOutputStream out = new ByteArrayOutputStream()) {
            byte[] buffer = new byte[8192];
            int n;
            while ((n = in.read(buffer)) != -1) {
                if (Thread.currentThread().isInterrupted()) throw new IOException("请求已取消。");
                if (out.size() + n > limit) throw new IOException("返回内容过大。");
                out.write(buffer, 0, n);
            }
            return out.toString("UTF-8");
        }
    }

    private static JSONObject json(String raw) throws IOException {
        try { return new JSONObject(raw); }
        catch (JSONException e) { throw new IOException("服务未返回可读取的数据。", e); }
    }
}
