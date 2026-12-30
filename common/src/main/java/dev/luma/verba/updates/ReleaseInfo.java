package dev.luma.verba.updates;

import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.URL;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
import java.util.Arrays;
import java.util.List;
import java.util.Locale;

/** Public GitHub Releases only. Never send account tokens or user-supplied URLs. */
final class ReleaseInfo {
    static final String PACKAGE = "dev.luma.verba.smarttv";
    static final String ROOT = "https://github.com/benjamin1108/VerbaTV/releases/";
    static final int CHECK_MS = 12000;
    private static final UpdateChecks CHECKS = new UpdateChecks(ReleaseInfo::readManifest, CHECK_MS);
    private static final int MAX_METADATA = 16384;
    final String version, asset, digest;
    final int code, size;

    private ReleaseInfo(JSONObject json, List<String> supported) throws JSONException, IOException {
        if (!PACKAGE.equals(json.getString("packageName"))) throw new UpdateError("应用标识不匹配");
        version = json.getString("versionName");
        code = positive(json, "versionCode", Integer.MAX_VALUE);
        if (!version.matches("[0-9]{1,6}\\.[0-9]{1,6}\\.[0-9]{1,6}"))
            throw new UpdateError("版本信息无效");
        JSONObject artifacts = json.getJSONObject("artifacts");
        String abi = "universal";
        if (supported.contains("arm64-v8a") && artifacts.has("arm64-v8a")) abi = "arm64-v8a";
        else if (supported.contains("armeabi-v7a") && artifacts.has("armeabi-v7a")) abi = "armeabi-v7a";
        asset = "Verba-TV-" + abi + ".apk";
        JSONObject data = artifacts.getJSONObject(abi);
        size = positive(data, "bytes", 256 * 1024 * 1024);
        digest = data.getString("sha256");
        if (!digest.matches("[0-9a-f]{64}")) throw new UpdateError("更新文件信息无效");
    }

    private static int positive(JSONObject object, String name, int max) throws JSONException, IOException {
        Object value = object.get(name);
        if (value instanceof Integer || value instanceof Long) {
            long n = ((Number) value).longValue();
            if (n >= 1 && n <= max) return (int) n;
        }
        throw new UpdateError("更新清单数值无效");
    }

    static ReleaseInfo parse(String raw, boolean arm64) throws IOException {
        return parse(raw, arm64 ? new String[]{"arm64-v8a"} : new String[0]);
    }

    static ReleaseInfo parse(String raw, String[] abis) throws IOException {
        try {
            return new ReleaseInfo(new JSONObject(raw), Arrays.asList(abis));
        } catch (JSONException e) {
            throw new UpdateError("更新清单格式错误");
        }
    }

    static String latest() throws IOException { return CHECKS.read(); }

    private static String readManifest(Cancel token) throws IOException {
        URL latest = new URL(ROOT + "latest/download/update.json");
        try (Download.Reply r = GitHubHttp.INSTANCE.manifest(latest, token)) {
            if (r.code != 200) throw UpdateError.http(r.code);
            if (r.length > MAX_METADATA) throw new UpdateError("更新清单异常");
            ByteArrayOutputStream out = new ByteArrayOutputStream();
            byte[] buffer = new byte[4096];
            int n;
            while ((n = r.body.read(buffer)) != -1) {
                token.check();
                if (out.size() + n > MAX_METADATA) throw new UpdateError("更新清单异常");
                out.write(buffer, 0, n);
            }
            return out.toString(StandardCharsets.UTF_8.name());
        }
    }

    static boolean trusted(URL u) {
        if (!"https".equals(u.getProtocol()) || u.getUserInfo() != null ||
                (u.getPort() != -1 && u.getPort() != 443)) return false;
        String host = u.getHost().toLowerCase(Locale.US);
        String path = u.getPath();
        return ("github.com".equals(host) && path.startsWith("/benjamin1108/VerbaTV/releases/")
                && !path.contains("..") && !path.contains("%") && !path.contains("\\"))
                || "release-assets.githubusercontent.com".equals(host)
                || "objects.githubusercontent.com".equals(host)
                || "github-releases.githubusercontent.com".equals(host);
    }

    <T> void verifyIdentity(String name, String versionName, long installed, long candidate,
                            T[] currentSigners, T[] signers) throws IOException {
        if (!PACKAGE.equals(name) || !version.equals(versionName) || code != candidate || candidate <= installed)
            throw new UpdateError("安装包名称或版本不匹配，已阻止安装");
        if (currentSigners == null || signers == null || currentSigners.length != 1 || signers.length != 1
                || currentSigners[0] == null || !currentSigners[0].equals(signers[0]))
            throw new UpdateError("签名不匹配，已阻止安装");
    }

    interface Progress { void set(int percent); }

    void verify(File file, Cancel token) throws IOException {
        if (file.length() != size) throw new UpdateError("文件大小不匹配");
        try (InputStream in = new FileInputStream(file)) {
            copy(in, null, null, token);
        }
    }

    void copy(InputStream in, OutputStream out, Progress listener) throws IOException {
        copy(in, out, listener, new Cancel());
    }

    private void copy(InputStream in, OutputStream out, Progress listener, Cancel token) throws IOException {
        MessageDigest sha;
        try { sha = MessageDigest.getInstance("SHA-256"); }
        catch (NoSuchAlgorithmException e) { throw new IOException(e); }
        byte[] buffer = new byte[65536];
        int count = 0, n, last = -1;
        while ((n = in.read(buffer)) != -1) {
            token.check();
            count += n;
            if (count > size) throw new UpdateError("文件大小不匹配");
            if (out != null) out.write(buffer, 0, n);
            sha.update(buffer, 0, n);
            int percent = (int) (100L * count / size);
            if (last != percent && listener != null) listener.set(last = percent);
        }
        StringBuilder hex = new StringBuilder();
        for (byte b : sha.digest()) hex.append(String.format(Locale.US, "%02x", b & 255));
        if (count != size || !digest.contentEquals(hex)) throw new UpdateError("安装包校验失败，请重新下载");
    }
}
