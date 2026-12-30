package dev.luma.verba.updates;

import java.io.FilterInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.net.InetAddress;
import java.net.InetSocketAddress;
import java.net.Proxy;
import java.util.List;

import okhttp3.Call;
import okhttp3.Connection;
import okhttp3.EventListener;
import okhttp3.Handshake;
import okhttp3.Request;
import okhttp3.Response;

/** One listener per hop, only when explicitly enabled. No URLs, addresses, headers or exception messages. */
final class UpdateTrace extends EventListener {
    interface Sink { void log(String message); }
    static volatile Sink sink;
    private final String prefix;
    private final long start = now();
    private long dns, connect, tls, sent;
    private boolean first = true;

    UpdateTrace(int lane, int hop) {
        prefix = "lane=" + lane + " hop=" + hop + " ";
    }

    static long now() { return System.nanoTime() / 1_000_000; }

    private void report(String text) {
        Sink out = sink;
        if (out != null) out.log(prefix + text);
    }

    @Override public void dnsStart(Call c, String host) { dns = now(); }
    @Override public void dnsEnd(Call c, String host, List<InetAddress> addresses) {
        report("dnsMs=" + (now() - dns));
    }
    @Override public void connectStart(Call c, InetSocketAddress address, Proxy proxy) { connect = now(); }
    @Override public void secureConnectStart(Call c) {
        tls = now();
        report("tcpMs=" + (tls - connect));
    }
    @Override public void secureConnectEnd(Call c, Handshake h) { report("tlsMs=" + (now() - tls)); }
    @Override public void connectionAcquired(Call c, Connection connection) {
        report("proxy=" + connection.route().proxy().type() + " protocol=" + connection.protocol()
                + " reused=" + (connect == 0));
    }
    @Override public void requestHeadersEnd(Call c, Request r) { sent = now(); }
    @Override public void responseHeadersEnd(Call c, Response r) {
        report("http=" + r.code() + " headerMs=" + (now() - sent) + " elapsedMs=" + (now() - start));
    }
    @Override public void responseBodyEnd(Call c, long count) {
        report("bytes=" + count + " elapsedMs=" + (now() - start));
    }
    @Override public void callFailed(Call c, IOException e) { report("failedMs=" + (now() - start)); }

    InputStream body(InputStream input) {
        return new FilterInputStream(input) {
            @Override public int read(byte[] b, int off, int len) throws IOException {
                int n = super.read(b, off, len);
                if (first && n > 0) {
                    first = false;
                    report("firstByteMs=" + (now() - start));
                }
                return n;
            }
        };
    }
}
