package dev.luma.verba.updates;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.InterruptedIOException;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Locale;
import javax.net.ssl.HttpsURLConnection;

/** Public GitHub Releases only. Never send account tokens or user-supplied URLs. */
final class ReleaseInfo {
    static final String PACKAGE = "dev.luma.verba.smarttv";
    static final String ROOT = "https://github.com/benjamin1108/VerbaTV/releases/";
    private static final int MAX_METADATA = 16384;
    final String version, asset, digest;
    final int code, size;

    private ReleaseInfo(JSONObject json, boolean arm64) throws JSONException, IOException {
        if (!PACKAGE.equals(json.getString("packageName"))) throw new IOException("应用标识不匹配");
        version = json.getString("versionName");
        code = json.getInt("versionCode");
        if (!version.matches("[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}") || code < 1)
            throw new IOException("版本信息无效");
        JSONObject artifacts = json.getJSONObject("artifacts");
        String abi = arm64 && artifacts.has("arm64-v8a") ? "arm64-v8a" : "universal";
        asset = "Verba-TV-" + abi + ".apk";
        JSONObject data = artifacts.getJSONObject(abi);
        size = data.getInt("bytes");
        digest = data.getString("sha256");
        if (size < 1 || size > 256 * 1024 * 1024 || !digest.matches("[0-9a-f]{64}"))
            throw new IOException("更新文件信息无效");
    }

    static ReleaseInfo parse(String raw, boolean arm64) throws IOException {
        try {
            return new ReleaseInfo(new JSONObject(raw), arm64);
        } catch (JSONException e) {
            throw new IOException("更新清单格式错误");
        }
    }

    static String latest() throws IOException {
        HttpsURLConnection c = open(new URL(ROOT + "latest/download/update.json"));
        try (InputStream in = c.getInputStream()) {
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[4096];
            int n;
            while ((n = in.read(buffer)) != -1) {
                if (out.size() + n > MAX_METADATA) throw new IOException("更新清单异常");
                out.write(buffer, 0, n);
            }
            return out.toString(StandardCharsets.UTF_8.name());
        } finally {
            c.disconnect();
        }
    }

    static boolean trusted(URL u) {
        if (!"https".equals(u.getProtocol()) || u.getUserInfo() != null ||
                (u.getPort() != -1 && u.getPort() != 443)) return false;
        String host = u.getHost().toLowerCase(Locale.US);
        return ("github.com".equals(host) && u.getPath().startsWith("/benjamin1108/VerbaTV/releases/"))
                || "release-assets.githubusercontent.com".equals(host)
                || "objects.githubusercontent.com".equals(host)
                || "github-releases.githubusercontent.com".equals(host);
    }

    private static HttpsURLConnection open(URL url) throws IOException {
        for (int hop = 0; hop <= 5 && trusted(url); hop++) {
            HttpsURLConnection c = (HttpsURLConnection) url.openConnection();
            c.setInstanceFollowRedirects(false);
            c.setUseCaches(false);
            c.setConnectTimeout(11000);
            c.setReadTimeout(22000);
            c.setRequestProperty("Accept-Encoding", "identity");
            c.setRequestProperty("User-Agent", "VerbaTV-AndroidTV");
            boolean success = false;
            try {
                int status = c.getResponseCode();
                if (status == 200) {
                    success = true;
                    return c;
                }
                String location = c.getHeaderField("Location");
                if (status < 300 || status > 399 || location == null) throw new IOException("GitHub HTTP " + status);
                url = new URL(url, location);
            } finally {
                if (!success) c.disconnect();
            }
        }
        throw new IOException("无效的更新来源");
    }

    interface Progress { void set(int percent); }

    void download(File tmp, Progress listener) throws IOException {
        HttpsURLConnection c = open(new URL(ROOT + "download/v" + version + "/" + asset));
        try (InputStream in = c.getInputStream(); FileOutputStream out = new FileOutputStream(tmp)) {
            copy(in, out, listener);
        } finally {
            c.disconnect();
        }
    }

    void copy(InputStream in, java.io.OutputStream out, Progress listener) throws IOException {
        MessageDigest sha;
        try { sha = MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException e) { throw new IOException(e); }
        byte[] buffer = new byte[65536];
        int count = 0, n, last = -1;
        while ((n = in.read(buffer)) != -1) {
            if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException();
            count += n;
            if (count > size) throw new IOException("文件大小不匹配");
            out.write(buffer, 0, n);
            sha.update(buffer, 0, n);
            int percent = (int) (100L * count / size);
            if (last != percent) listener.set(last = percent);
        }
        StringBuilder hex = new StringBuilder();
        for (byte b : sha.digest()) hex.append(String.format(Locale.US, "%02x", b & 255));
        if (count != size || !digest.contentEquals(hex)) throw new IOException("安装包校验失败");
    }
}
