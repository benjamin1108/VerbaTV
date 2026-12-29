package dev.luma.youtubetv;

import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.SecureRandom;
import java.util.*;
import java.util.concurrent.*;
import javax.net.ssl.*;

/** Short-lived, one-interface HTTPS listener. No logging, filesystem, redirects or URL inputs. */
final class PhoneServer implements Closeable {
    private static final int SHOW_PAGE = 1000;
    private final PairingSession session;
    private final PairingSession.Verify verify;
    private final Runnable accepted;
    private final SSLServerSocket listener;
    private final String origin, nonce;
    private final byte[] page;
    private final Set<Socket> sockets = new HashSet<>();
    private final ExecutorService workers = Executors.newFixedThreadPool(4);
    private volatile boolean closed;

    PhoneServer(SSLContext tls, InetAddress local, PairingSession session, String provider,
                PairingSession.Verify verify, Runnable accepted) throws IOException {
        if (!local.isSiteLocalAddress() && !local.isLoopbackAddress()) throw new IOException("LAN only");
        this.session = session;
        this.verify = verify;
        this.accepted = accepted;
        byte[] salt = new byte[16];
        new SecureRandom().nextBytes(salt);
        nonce = PairingSession.hex(salt);
        page = PhonePage.render(provider, nonce);
        listener = (SSLServerSocket) tls.getServerSocketFactory().createServerSocket(0, 4, local);
        List<String> protocols = new ArrayList<>(Arrays.asList(listener.getSupportedProtocols()));
        protocols.retainAll(Arrays.asList("TLSv1.3", "TLSv1.2"));
        listener.setEnabledProtocols(protocols.toArray(new String[0]));
        listener.setSoTimeout(800);
        origin = "https://" + local.getHostAddress() + ":" + listener.getLocalPort();
    }

    String url() { return origin + "/#" + session.token; }
    void start() { new Thread(this::listen, "Verba-LocalSetup").start(); }

    private void listen() {
        try {
            while (!closed && session.left() > 0) {
                try {
                    Socket socket = listener.accept();
                    synchronized (sockets) {
                        if (closed || sockets.size() >= 4) { socket.close(); continue; }
                        sockets.add(socket);
                        workers.execute(() -> serve(socket));
                    }
                } catch (SocketTimeoutException ignored) { }
            }
        } catch (IOException | RejectedExecutionException ignored) {
        } finally { close(); }
    }

    private void serve(Socket socket) {
        boolean success = false;
        try (Socket client = socket) {
            client.setSoTimeout(6000);
            InputStream in = new BufferedInputStream(client.getInputStream());
            int status = request(in);
            success = status == 200;
            boolean show = status == SHOW_PAGE;
            if (show) status = 200;
            String header = "HTTP/1.1 " + status + (status == 200 ? " OK" : " Error")
                    + "\r\nContent-Type: text/html; charset=utf-8\r\nConnection: close\r\nCache-Control: no-store"
                    + "\r\nReferrer-Policy: no-referrer\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY"
                    + "\r\nContent-Security-Policy: default-src 'none'; connect-src 'self'; form-action 'none'; base-uri 'none';"
                    + " frame-ancestors 'none'; style-src 'nonce-" + nonce + "'; script-src 'nonce-" + nonce + "'"
                    + "\r\nContent-Length: " + (show ? page.length : 0) + "\r\n\r\n";
            OutputStream out = client.getOutputStream();
            out.write(header.getBytes(StandardCharsets.US_ASCII));
            if (show) out.write(page);
            out.flush();
        } catch (IOException | RuntimeException ignored) {
            // Never attach a request, key, provider body or ticket to exceptions.
        } finally {
            synchronized (sockets) { sockets.remove(socket); }
            if (success && !closed) accepted.run();
        }
    }

    private int request(InputStream in) throws IOException {
        String first = line(in);
        boolean get = first.equals("GET / HTTP/1.1");
        if (!get && !first.equals("POST /submit HTTP/1.1")) return 404;
        Map<String, String> headers = new HashMap<>();
        int size = 0;
        while (true) {
            String value = line(in);
            if (value.isEmpty()) break;
            int split = value.indexOf(':');
            if ((size += value.length()) > 16384 || split <= 0) return 400;
            String name = value.substring(0, split).toLowerCase(Locale.ROOT);
            if (headers.put(name, value.substring(split + 1).trim()) != null) return 400;
        }
        if (!origin.equals("https://" + headers.get("host")) || headers.containsKey("transfer-encoding")) return 403;
        if (get) return SHOW_PAGE;
        if (!origin.equals(headers.get("origin"))) return 403;
        String content = headers.get("content-type");
        if (content == null || !content.split(";", 2)[0].equalsIgnoreCase("text/plain")) return 415;
        String n = headers.get("content-length");
        if (n == null || !n.matches("[0-9]{1,4}")) return 400;
        int length = Integer.parseInt(n);
        if (length < 1 || length > 4096) return 400;
        byte[] body = new byte[length];
        try {
            new DataInputStream(in).readFully(body);
            return session.submit(headers.get("x-verba-pair"), new String(body, StandardCharsets.UTF_8), verify);
        } finally { Arrays.fill(body, (byte) 0); }
    }

    private static String line(InputStream in) throws IOException {
        StringBuilder b = new StringBuilder();
        while (b.length() < 4096) {
            int c = in.read();
            if (c == '\r' && in.read() == '\n') return b.toString();
            if (c < 32 || c > 126) throw new IOException();
            b.append((char)c);
        }
        throw new IOException();
    }

    @Override public void close() {
        closed = true;
        session.close();
        try { listener.close(); } catch (IOException ignored) { }
        synchronized (sockets) {
            for (Socket socket : sockets) try { socket.close(); } catch (IOException ignored) { }
        }
        workers.shutdownNow();
    }
}
