package dev.luma.youtubetv;

import android.content.Context;
import android.os.SystemClock;
import dev.luma.tv.drive.DeviceVault;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.IOException;
import java.util.HashMap;
import java.util.Map;

/** Google device authorization using the TV client registered by this app's publisher. */
final class GoogleTvAuth {
    static final String UNAVAILABLE = "此版本暂未开放 YouTube 账号登录。";
    private static final String RECORD = "youtube.google-oauth.v1";
    private static final String DEVICE = "https://oauth2.googleapis.com/device/code";
    private static final String TOKEN = "https://oauth2.googleapis.com/token";
    private static final String SCOPE = "https://www.googleapis.com/auth/youtube.readonly";
    private final Context context;
    private final Object refreshLock = new Object();
    // A record is replaced atomically in storage and memory, never mutated in place.
    private JSONObject saved;
    private int loginGeneration;
    private YouTubeGateway.Login pending;
    private long expiresAt, nextPollAt;
    private boolean polling;

    GoogleTvAuth(Context context) {
        this.context = context.getApplicationContext();
    }

    private JSONObject state() throws IOException {
        if (saved != null) return saved;
        if (!hasOAuthClient()) {
            save(new JSONObject());
            return saved;
        }
        String raw = DeviceVault.read(context, RECORD);
        JSONObject session = restoreSession(raw, BuildConfig.GOOGLE_TV_CLIENT_ID);
        if (raw != null && !raw.equals(session.toString())) save(session);
        else saved = session;
        return saved;
    }

    static JSONObject restoreSession(String raw, String publisherClientId) {
        if (raw == null || publisherClientId == null || publisherClientId.isEmpty()) return new JSONObject();
        try {
            JSONObject old = new JSONObject(raw);
            Object refresh = old.opt("refresh");
            if (publisherClientId.equals(old.opt("clientId")) && refresh instanceof String && !((String) refresh).trim().isEmpty()) {
                Object token = old.opt("token");
                return account(publisherClientId, token instanceof String ? (String) token : "",
                        (String) refresh, old.optLong("expiry"));
            }
        } catch (JSONException ignored) {
            // An invalid legacy record cannot identify an authorized account.
        }
        return new JSONObject();
    }

    private void save(JSONObject next) throws IOException {
        DeviceVault.write(context, RECORD, next.length() == 0 ? null : next.toString());
        saved = next;
    }

    private static JSONObject account(String clientId, String token, String refresh, long expiry) {
        Map<String, Object> fields = new HashMap<>();
        fields.put("clientId", clientId);
        fields.put("token", token);
        fields.put("refresh", refresh);
        fields.put("expiry", expiry);
        return new JSONObject(fields);
    }

    synchronized boolean signedIn() {
        try {
            return !state().optString("refresh").isEmpty();
        } catch (IOException e) {
            return false;
        }
    }

    boolean hasOAuthClient() {
        return hasOAuthClient(BuildConfig.GOOGLE_TV_CLIENT_ID, BuildConfig.GOOGLE_TV_CLIENT_SECRET);
    }

    static boolean hasOAuthClient(String id, String secret) {
        return id != null && !id.trim().isEmpty() && secret != null && !secret.trim().isEmpty();
    }

    synchronized void cancelLogin() {
        loginGeneration++;
        pending = null;
        polling = false;
    }

    synchronized void signOut() throws IOException {
        cancelLogin();
        save(new JSONObject());
    }

    YouTubeGateway.Login beginLogin() throws IOException {
        int request;
        synchronized (this) {
            cancelLogin();
            request = loginGeneration;
        }
        YouTubeGateway.Login login = requestDeviceCode(BuildConfig.GOOGLE_TV_CLIENT_ID, BuildConfig.GOOGLE_TV_CLIENT_SECRET);
        synchronized (this) {
            if (request != loginGeneration) throw canceled();
            pending = login;
            long now = SystemClock.elapsedRealtime();
            expiresAt = now + login.expiresInSeconds * 1000L;
            nextPollAt = now + login.intervalSeconds * 1000L;
            return pending;
        }
    }

    static YouTubeGateway.Login requestDeviceCode(String id, String secret) throws IOException {
        if (!hasOAuthClient(id, secret)) throw new IOException(UNAVAILABLE);
        JSONObject reply;
        try {
            reply = YouTubeHttp.postForm(DEVICE, form("client_id", id, "scope", SCOPE));
        } catch (YouTubeHttp.Failure failure) {
            throw oauthError(failure);
        }
        String url = reply.optString("verification_url", reply.optString("verification_uri"));
        String code = reply.optString("user_code"), deviceCode = reply.optString("device_code");
        int lifespan = reply.optInt("expires_in", 0);
        if (url.isEmpty() || code.isEmpty() || deviceCode.isEmpty() || lifespan <= 0) {
            throw new IOException("Google 返回了不完整的设备授权信息。");
        }
        int interval = Math.max(1, reply.optInt("interval", 5));
        return new YouTubeGateway.Login(code, url, deviceCode, interval, lifespan);
    }

    boolean pollLogin(YouTubeGateway.Login login) throws IOException {
        Map<String, String> fields;
        synchronized (this) {
            checkPending(login);
            long now = SystemClock.elapsedRealtime();
            if (now >= expiresAt) {
                cancelLogin();
                throw new IOException("登录码已过期，请重新获取。");
            }
            if (polling || now < nextPollAt) return false;
            fields = form("client_id", BuildConfig.GOOGLE_TV_CLIENT_ID, "client_secret", BuildConfig.GOOGLE_TV_CLIENT_SECRET,
                    "device_code", login.deviceCode, "grant_type", "urn:ietf:params:oauth:grant-type:device_code");
            polling = true;
            nextPollAt = now + login.intervalSeconds * 1000L;
        }
        try {
            JSONObject reply = YouTubeHttp.postForm(TOKEN, fields);
            synchronized (this) {
                checkPending(login);
                // A new login must never inherit the previous account's refresh token.
                save(withToken(reply, ""));
                cancelLogin();
                return true;
            }
        } catch (YouTubeHttp.Failure failure) {
            synchronized (this) {
                checkPending(login);
                String error = code(failure);
                if ("slow_down".equals(error)) {
                    login.intervalSeconds += 5;
                    nextPollAt = SystemClock.elapsedRealtime() + login.intervalSeconds * 1000L;
                    return false;
                }
                if ("authorization_pending".equals(error)) return false;
                cancelLogin();
                throw oauthError(failure);
            }
        } finally {
            synchronized (this) {
                if (login == pending) polling = false;
            }
        }
    }

    String accessToken() throws IOException {
        return accessToken(null);
    }

    /** An authoritative Data API 401 can invalidate an access token before its advertised expiry. */
    String accessToken(String rejectedToken) throws IOException {
        // Keep concurrent home/search/player calls from spending the same refresh token twice.
        // signOut and cancelLogin can still run while this network operation is in flight.
        synchronized (refreshLock) {
            JSONObject old;
            String refresh;
            synchronized (this) {
                old = state();
                refresh = old.optString("refresh");
                if (refresh.isEmpty()) return "";
                if (old.optLong("expiry") > System.currentTimeMillis() + 60000 && !old.optString("token").isEmpty()
                        && !old.optString("token").equals(rejectedToken)) {
                    return old.optString("token");
                }
            }
            JSONObject reply;
            try {
                reply = YouTubeHttp.postForm(TOKEN, form("client_id", BuildConfig.GOOGLE_TV_CLIENT_ID, "client_secret",
                        BuildConfig.GOOGLE_TV_CLIENT_SECRET, "refresh_token", refresh, "grant_type", "refresh_token"));
            } catch (YouTubeHttp.Failure failure) {
                synchronized (this) {
                    if (saved != old) throw new IOException("Google 账号已变更，请重试。");
                    if ("invalid_grant".equals(code(failure))) {
                        save(new JSONObject());
                        throw new IOException("Google 授权已失效，请重新登录。");
                    }
                }
                throw oauthError(failure);
            }
            synchronized (this) {
                if (saved != old) throw new IOException("Google 账号已变更，请重试。");
                JSONObject next = withToken(reply, refresh);
                save(next);
                return next.optString("token");
            }
        }
    }

    private static JSONObject withToken(JSONObject reply, String previousRefresh) throws IOException {
        String token = reply.optString("access_token");
        String refresh = reply.optString("refresh_token", previousRefresh);
        int seconds = reply.optInt("expires_in");
        if (token.isEmpty() || refresh.isEmpty() || seconds <= 0 ||
                !"Bearer".equalsIgnoreCase(reply.optString("token_type", "Bearer"))) {
            throw new IOException("Google 返回的授权凭据不完整。");
        }
        String grants = " " + reply.optString("scope").trim() + " ";
        if (!grants.trim().isEmpty() && !grants.contains(" " + SCOPE + " ") &&
                !grants.contains(" https://www.googleapis.com/auth/youtube ")) {
            throw new IOException("此账号尚未授权读取 YouTube 数据。");
        }
        return account(BuildConfig.GOOGLE_TV_CLIENT_ID, token, refresh,
                System.currentTimeMillis() + seconds * 1000L);
    }

    private void checkPending(YouTubeGateway.Login login) throws IOException {
        if (login == null || pending != login) throw canceled();
    }

    private static IOException canceled() {
        return new IOException("设备登录已取消。");
    }

    private static String code(YouTubeHttp.Failure failure) {
        return failure.body == null ? "" : failure.body.optString("error", failure.body.optString("error_code"));
    }

    private static IOException oauthError(YouTubeHttp.Failure failure) {
        switch (code(failure)) {
            case "access_denied": return new IOException("Google 登录授权已被拒绝。");
            case "expired_token":
            case "invalid_grant": return new IOException("登录码已失效，请重新获取。");
            case "invalid_client":
            case "unauthorized_client": return new IOException("Google 尚未允许此版本登录。");
            case "admin_policy_enforced":
            case "org_internal": return new IOException("Google 账号所在组织限制了此应用的授权。");
            case "rate_limit_exceeded": return new IOException("设备登录请求过于频繁，请稍后再试。");
            default: return new IOException("Google 授权服务返回 HTTP " + failure.status + "，请稍后重试。");
        }
    }

    private static Map<String, String> form(String... pairs) {
        Map<String, String> result = new HashMap<>();
        for (int i = 0; i < pairs.length; i += 2) result.put(pairs[i], pairs[i + 1]);
        return result;
    }
}
