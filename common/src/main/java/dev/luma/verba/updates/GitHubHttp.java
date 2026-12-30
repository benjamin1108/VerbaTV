package dev.luma.verba.updates;

import java.io.IOException;
import java.net.URL;
import java.util.concurrent.TimeUnit;

import okhttp3.Call;
import okhttp3.ConnectionPool;
import okhttp3.CookieJar;
import okhttp3.OkHttpClient;
import okhttp3.Request;
import okhttp3.Response;

/** Isolated from player auth, logging interceptors and cookies. Use Android's default proxy selection. */
final class GitHubHttp implements Download.Network {
    static final GitHubHttp INSTANCE = new GitHubHttp();
    private final OkHttpClient[] lanes = new OkHttpClient[Download.LANES];
    private final OkHttpClient metadata;

    private GitHubHttp() {
        OkHttpClient base = new OkHttpClient.Builder()
                .followRedirects(false).followSslRedirects(false).cookieJar(CookieJar.NO_COOKIES)
                .connectTimeout(8, TimeUnit.SECONDS).readTimeout(14, TimeUnit.SECONDS).build();
        lanes[0] = base;
        // A multiplexed HTTP/2 connection still shares a TCP loss window. Keep a small
        // pool per lane so that one slow connection cannot stall every byte range.
        for (int i = 1; i < lanes.length; i++) {
            lanes[i] = base.newBuilder().connectionPool(new ConnectionPool(2, 90, TimeUnit.SECONDS)).build();
        }
        metadata = base.newBuilder().callTimeout(ReleaseInfo.CHECK_MS, TimeUnit.MILLISECONDS)
                .connectTimeout(5, TimeUnit.SECONDS).readTimeout(6, TimeUnit.SECONDS).build();
    }

    Download.Reply manifest(URL url, Cancel token) throws IOException {
        return open(metadata, url, -1, -1, -1, token);
    }

    @Override public Download.Reply get(URL url, int start, int end, int lane, Cancel token) throws IOException {
        return open(lanes[lane], url, start, end, lane, token);
    }

    private Download.Reply open(OkHttpClient client, URL url, int start, int end, int lane, Cancel token) throws IOException {
        for (int hop = 0; hop < 6 && ReleaseInfo.trusted(url); hop++) {
            Request.Builder request = new Request.Builder().url(url)
                    .header("Accept-Encoding", "identity").header("User-Agent", "VerbaTV-AndroidTV");
            if (start >= 0) request.header("Range", "bytes=" + start + "-" + end);
            Request req = request.build();
            if (!ReleaseInfo.trusted(req.url().url())) break;
            UpdateTrace trace = UpdateTrace.sink == null ? null : new UpdateTrace(lane, hop);
            OkHttpClient configured = trace == null ? client : client.newBuilder().eventListener(trace).build();
            Call call = configured.newCall(req);
            Runnable abort = call::cancel;
            token.add(abort);
            Response response = null;
            boolean handedOff = false;
            try {
                response = call.execute();
                if (response.isRedirect()) {
                    String dest = response.header("Location");
                    if (dest == null) break;
                    url = new URL(url, dest);
                    continue;
                }
                if (response.body() == null) throw new UpdateError("GitHub 返回空响应");
                Response opened = response;
                Download.Reply result = new Download.Reply(req.url().url(), response.code(),
                        response.body().contentLength(), response.header("Content-Range"),
                        response.header("Content-Encoding", "identity"),
                        trace == null ? response.body().byteStream() : trace.body(response.body().byteStream()), () -> {
                            token.remove(abort);
                            opened.close();
                        });
                handedOff = true;
                return result;
            } finally {
                if (!handedOff) {
                    token.remove(abort);
                    if (response != null) response.close();
                }
            }
        }
        throw new UpdateError("无效的更新来源或重定向次数过多");
    }
}
