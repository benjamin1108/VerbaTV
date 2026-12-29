package dev.luma.youtubetv;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.KeyStore;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;
import javax.net.ssl.*;

public final class PairingChecks {
    static void check(boolean ok, String label) { if (!ok) throw new AssertionError(label); }
    static final String FAKE = "SYNTHETIC-NOT-A-SECRET";
    static final AtomicLong clock = new AtomicLong(3000);
    static PairingSession session() { return new PairingSession(clock::get); }
    public static void main(String[] args) throws Exception {
        PairingSession a = session(), b = session();
        check(a.token.length() >= 32 && !a.token.equals(b.token), "Random per-session tickets");
        check(a.submit(b.token, FAKE, key -> 200) == 403, "Cannot pair with another TV");
        check(a.submit(a.token, "two keys", key -> 200) == 400, "Reject whitespace");
        check(a.submit(a.token, "a\nb", key -> 200) == 400, "No header injection");
        check(a.submit(a.token, FAKE, key -> 422) == 422, "Provider rejection");
        check(a.submit(a.token, FAKE, key -> 503) == 503, "Transport error allows retry");
        check(a.submit(a.token, FAKE, key -> key.equals(FAKE) ? 200 : 400) == 200, "Success after retry");
        check(a.submit(a.token, FAKE, key -> 200) == 409, "One use");
        b.close();
        check(b.submit(b.token, FAKE, key -> 200) == 410, "Cancel");
        PairingSession c = session();
        clock.addAndGet(180000);
        check(c.submit(c.token, FAKE, key -> 200) == 410, "Expiry independent of wall clock");
        PairingSession d = session();
        check(d.submit(d.token, FAKE, key -> { clock.addAndGet(180000); return 200; }) == 410, "Expiry mid-validation");
        PairingSession e = session();
        CountDownLatch verifying = new CountDownLatch(1), finish = new CountDownLatch(1);
        FutureTask<Integer> first = new FutureTask<>(() -> e.submit(e.token, FAKE, key -> {
            verifying.countDown();
            try { finish.await(5, TimeUnit.SECONDS); } catch (InterruptedException ex) { throw new AssertionError(ex); }
            return 200;
        }));
        new Thread(first).start();
        check(verifying.await(3, TimeUnit.SECONDS), "First request entered");
        check(e.submit(e.token, FAKE, key -> 200) == 409, "Concurrent duplicate");
        e.close(); finish.countDown();
        check(first.get() == 410, "Cancel mid-validation");
        PairingSession attempts = session();
        for (int i=0;i<6;i++) check(attempts.submit(attempts.token,FAKE,k -> 422)==422,"Invalid attempts");
        check(attempts.submit(attempts.token,FAKE,k -> 200)==429,"Attempt limit");
        https(args[0]);
        System.out.println("Pairing, duplicate, expiry, cancellation, credential redaction and TLS loopback passed.");
    }

    private static SSLContext tls(String path) throws Exception {
        KeyStore store = KeyStore.getInstance("PKCS12");
        char[] pass = "temporary-fixture".toCharArray();
        try (InputStream in = new FileInputStream(path)) { store.load(in, pass); }
        KeyManagerFactory km = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm());
        km.init(store, pass);
        TrustManagerFactory tm = TrustManagerFactory.getInstance(TrustManagerFactory.getDefaultAlgorithm());
        tm.init(store);
        SSLContext context = SSLContext.getInstance("TLS");
        context.init(km.getKeyManagers(), tm.getTrustManagers(), null);
        return context;
    }

    static String send(SSLContext context, String url, String target, String token, String origin) throws Exception {
        URL address = new URL(url);
        try (SSLSocket socket = (SSLSocket) context.getSocketFactory().createSocket(address.getHost(), address.getPort())) {
            socket.setSoTimeout(5000);
            SSLParameters parameters = socket.getSSLParameters();
            parameters.setEndpointIdentificationAlgorithm("HTTPS");
            socket.setSSLParameters(parameters);
            String request = (token == null ? "GET " : "POST ") + target + " HTTP/1.1\r\nHost: " + address.getAuthority() + "\r\n"
                    + (token == null ? "\r\n" : "Origin: " + origin + "\r\nContent-Type: text/plain;charset=UTF-8\r\nX-Verba-Pair: "
                    + token + "\r\nContent-Length: " + FAKE.length() + "\r\n\r\n" + FAKE);
            socket.getOutputStream().write(request.getBytes(StandardCharsets.UTF_8));
            String response = new String(socket.getInputStream().readAllBytes(), StandardCharsets.UTF_8);
            check(!response.contains(FAKE) && !response.contains(address.getRef()), "No secret or server-supplied ticket in response");
            return response;
        }
    }

    static void https(String file) throws Exception {
        SSLContext tls = tls(file);
        PairingSession s = session();
        AtomicInteger calls = new AtomicInteger(), deliveries = new AtomicInteger();
        try (PhoneServer server = new PhoneServer(tls, InetAddress.getByName("127.0.0.1"), s, "Gemini", key -> {
            check(key.equals(FAKE), "Exact request body");
            return calls.incrementAndGet() == 1 ? 422 : 200;
        }, deliveries::incrementAndGet)) {
            server.start();
            String url = server.url();
            String origin = "https://" + new URL(url).getAuthority();
            check(url.equals(origin + "/#" + s.token) && !url.contains(FAKE), "URL only contains ephemeral ticket");
            String page = send(tls, url, "/", null, null);
            check(page.startsWith("HTTP/1.1 200") && page.contains("no-store") && page.contains("Content-Security-Policy")
                    && page.contains("password") && page.contains("Gemini") && page.contains("replaceState"), "Protected phone page");
            check(send(tls, url, "/?key=blocked", null, null).startsWith("HTTP/1.1 404"), "No query credentials");
            check(send(tls, url, "/submit", s.token, "https://other.example").startsWith("HTTP/1.1 403"), "CSRF rejected");
            check(send(tls, url, "/submit", "other", origin).startsWith("HTTP/1.1 403"), "Ticket checked");
            for (int code : new int[]{422,200,409}) check(send(tls, url, "/submit", s.token, origin).startsWith("HTTP/1.1 " + code), "HTTP " + code);
            check(calls.get() == 2 && deliveries.get() == 1, "Single TV handoff");
        }
    }
}
