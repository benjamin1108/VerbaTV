package dev.luma.youtubetv;

import java.io.ByteArrayInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.charset.StandardCharsets;
import java.security.cert.Certificate;
import java.util.Arrays;
import javax.net.ssl.HttpsURLConnection;

/** Offline checks for compatible service URLs, model lists, and credentials on redirects. */
public final class ModelDirectoryChecks {
    private static Reply last;
    private static int status = 200;
    private static byte[] body;

    private static final class Reply extends HttpsURLConnection {
        boolean closed;
        Reply(URL url) { super(url); }
        public void connect() { }
        public void disconnect() { closed = true; }
        public boolean usingProxy() { return false; }
        public int getResponseCode() { return status; }
        public InputStream getInputStream() { return new ByteArrayInputStream(body); }
        public String getCipherSuite() { return "fixture"; }
        public Certificate[] getLocalCertificates() { return null; }
        public Certificate[] getServerCertificates() { return null; }
    }

    private static TranslationSettings config(String base, String key) {
        return new TranslationSettings(base, key, "current", "English", TranslationSettings.BILINGUAL);
    }

    private static void require(boolean value, String message) {
        if (!value) throw new AssertionError(message);
    }

    private static void expectError(TranslationSettings settings) throws Exception {
        try {
            new ModelDirectory().fetch(settings);
            throw new AssertionError("Expected request to fail");
        } catch (IOException expected) { }
    }

    public static void main(String[] args) throws Exception {
        URL.setURLStreamHandlerFactory(protocol -> !"https".equals(protocol) ? null : new URLStreamHandler() {
            @Override protected URLConnection openConnection(URL u) { return last = new Reply(u); }
        });
        body = "{\"data\":[{\"id\":\"b\"},{\"id\":\"current\"},{\"id\":\"b\"},{\"id\":42}]}"
                .getBytes(StandardCharsets.UTF_8);
        for (String suffix : new String[]{"/v1", "/v1/", "/v1/chat/completions", ""}) {
            String[] names = new ModelDirectory().fetch(config("https://fixture.example" + suffix, "test-key"));
            require(Arrays.equals(names, new String[]{"current", "b"}), "deduplicated ID list");
            require(last.getURL().toString().equals("https://fixture.example/v1/models"), "models URL");
            require(last.getRequestMethod().equals("GET") && !last.getInstanceFollowRedirects(), "GET without redirects");
            require("Bearer test-key".equals(last.getRequestProperty("Authorization")), "bearer");
            require(last.closed, "connection released");
        }
        new ModelDirectory().fetch(config("https://fixture.example:8443/custom/api/chat/completions", "test-key"));
        require(last.getURL().toString().equals("https://fixture.example:8443/custom/api/models"), "custom service root");
        status = 302;
        expectError(config("https://fixture.example", "test-key"));
        require(!last.getInstanceFollowRedirects() && last.closed, "redirect rejected");
        status = 200;
        body = "{\"data\":[]}".getBytes(StandardCharsets.UTF_8);
        expectError(config("https://fixture.example", "test-key"));
        body = new byte[1024 * 1024 + 1];
        expectError(config("https://fixture.example", "test-key"));
        last = null;
        expectError(config("https://fixture.example", ""));
        expectError(config("https://fixture.example", "bad\nkey"));
        expectError(config("http://fixture.example", "test-key"));
        require(last == null, "reject invalid input before networking");
        System.out.println("Model directory checks passed");
    }
}
