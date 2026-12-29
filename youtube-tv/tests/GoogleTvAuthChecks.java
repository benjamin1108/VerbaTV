package dev.luma.youtubetv;

import org.json.JSONObject;

import java.io.ByteArrayInputStream;
import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InputStream;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLDecoder;
import java.net.URLStreamHandler;
import java.nio.charset.StandardCharsets;
import java.util.HashMap;
import java.util.Map;

/** Exercises publisher configuration, upgrades from viewer-entered settings and the Google device request. */
public final class GoogleTvAuthChecks {
    private static final String CLIENT = "100000000000-fixture.apps.googleusercontent.com";
    private static final String SECRET = "fixture-client-secret";
    private static final String VERIFY = "https://www.google.com/device";
    private static int requests;
    private static String response;
    private static Reply last;

    private static final class Reply extends HttpURLConnection {
        final ByteArrayOutputStream body = new ByteArrayOutputStream();
        Reply(URL url) { super(url); }
        @Override public void connect() {}
        @Override public boolean usingProxy() { return false; }
        @Override public void disconnect() {}
        @Override public OutputStream getOutputStream() { return body; }
        @Override public int getResponseCode() { return HTTP_OK; }
        @Override public InputStream getInputStream() {
            return new ByteArrayInputStream(response.getBytes(StandardCharsets.UTF_8));
        }
    }

    private static void require(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    private static void checkMigration() throws Exception {
        JSONObject old = new JSONObject().put("clientId", CLIENT).put("secret", "old-viewer-input")
                .put("refresh", "fixture-refresh").put("token", "fixture-access").put("expiry", 12345L);
        JSONObject restored = GoogleTvAuth.restoreSession(old.toString(), CLIENT);
        require(restored.optString("refresh").equals("fixture-refresh")
                && restored.optString("token").equals("fixture-access") && restored.optLong("expiry") == 12345L,
                "matching publisher retains the existing signed-in session");
        require(!restored.has("secret"), "saved viewer input must not be retained as a client secret");
        require(GoogleTvAuth.restoreSession(old.toString(), "other.apps.googleusercontent.com")
                .optString("refresh").isEmpty(), "a different publisher cannot reuse the previous grant");
        require(GoogleTvAuth.restoreSession(old.toString(), "").optString("refresh").isEmpty(),
                "local state cannot enable sign-in in an unconfigured build");
        old.put("refresh", "");
        require(!GoogleTvAuth.restoreSession(old.toString(), CLIENT).has("secret"),
                "signed-out legacy input is discarded");
        require(GoogleTvAuth.restoreSession("bad json", CLIENT).length() == 0, "unreadable old state recovers");
        require(GoogleTvAuth.restoreSession(null, CLIENT).length() == 0, "fresh install starts signed out");
    }

    private static Map<String, String> form(byte[] data) throws Exception {
        Map<String, String> values = new HashMap<>();
        for (String pair : new String(data, StandardCharsets.UTF_8).split("&")) {
            String[] parts = pair.split("=", 2);
            values.put(URLDecoder.decode(parts[0], "UTF-8"), URLDecoder.decode(parts[1], "UTF-8"));
        }
        return values;
    }

    private static void expectFailure(String id, String secret) throws Exception {
        try {
            GoogleTvAuth.requestDeviceCode(id, secret);
            throw new AssertionError("Expected a new device request to fail");
        } catch (IOException expected) { }
    }

    public static void main(String[] args) throws Exception {
        checkMigration();
        require(GoogleTvAuth.hasOAuthClient(CLIENT, SECRET), "publisher pair enables login");
        require(!GoogleTvAuth.hasOAuthClient("", "") && !GoogleTvAuth.hasOAuthClient(CLIENT, "")
                && !GoogleTvAuth.hasOAuthClient("", SECRET), "incomplete registration cannot enable login");
        URL.setURLStreamHandlerFactory(protocol -> "https".equals(protocol) ? new URLStreamHandler() {
            @Override protected URLConnection openConnection(URL url) {
                require("oauth2.googleapis.com".equals(url.getHost()) && "/device/code".equals(url.getPath()),
                        "device code must be requested from Google's device endpoint");
                requests++;
                return last = new Reply(url);
            }
        } : null);
        expectFailure("", "");
        expectFailure(CLIENT, "");
        expectFailure("", SECRET);
        require(requests == 0, "no network on an unconfigured or half-configured build");

        response = new JSONObject().put("verification_url", VERIFY).put("user_code", "aBcD-EfGH")
                .put("device_code", "fixture-private-device-code").put("interval", 8).put("expires_in", 600).toString();
        YouTubeGateway.Login login = GoogleTvAuth.requestDeviceCode(CLIENT, SECRET);
        require(requests == 1 && "POST".equals(last.getRequestMethod()) && !last.getInstanceFollowRedirects(),
                "one direct Google device authorization request");
        Map<String, String> sent = form(last.body.toByteArray());
        require(sent.size() == 2 && CLIENT.equals(sent.get("client_id"))
                && "https://www.googleapis.com/auth/youtube.readonly".equals(sent.get("scope")),
                "device request identifies only the publisher and the read-only scope");
        require(VERIFY.equals(login.url) && "aBcD-EfGH".equals(login.code)
                && login.intervalSeconds == 8 && login.expiresInSeconds == 600,
                "display verification URL and case-sensitive user code supplied by the server");
        response = new JSONObject().put("verification_url", VERIFY).put("device_code", "fixture").toString();
        expectFailure(CLIENT, SECRET);
        System.out.println("Google TV publisher configuration, session migration and device login checks passed.");
    }
}
