package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.IOException;
import java.net.URLEncoder;
import java.util.ArrayList;
import java.util.Collections;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

/** Signed-in channel directory and upload playlists from the YouTube Data API. */
final class SubscriptionChannels {
    private static final int CHANNELS_PER_PAGE = 6;
    private static final int UPLOADS_PER_CHANNEL = 4;
    static final class Channel {
        final String id, name;
        Channel(String id, String name) { this.id = id; this.name = name; }
    }
    static final class Directory {
        final List<Channel> channels = new ArrayList<>();
        final String next;
        Directory(String next) { this.next = next; }
    }

    interface Request {
        JSONObject get(String resource, String cursor, int limit, String... parameters) throws IOException;
    }
    private final Request api;
    SubscriptionChannels(GoogleTvAuth auth) {
        this((resource, cursor, limit, parameters) -> get(auth, resource, cursor, limit, parameters));
    }
    SubscriptionChannels(Request api) { this.api = api; }

    Directory list(String cursor) throws IOException {
        return list(cursor, 50, "alphabetical");
    }

    private Directory list(String cursor, int limit, String order) throws IOException {
        JSONObject response = api.get("subscriptions", cursor, limit, "part", "snippet", "mine", "true", "order", order);
        Directory directory = new Directory(response.optString("nextPageToken"));
        JSONArray items = response.optJSONArray("items");
        if (items != null) for (int i = 0; i < items.length(); i++) {
            JSONObject snippet = YouTubeCatalog.object(items.optJSONObject(i), "snippet");
            String id = YouTubeCatalog.object(snippet, "resourceId").optString("channelId");
            if (!id.isEmpty()) directory.channels.add(new Channel(id, snippet.optString("title")));
        }
        return directory;
    }

    String uploadPlaylist(String channel) throws IOException {
        JSONObject response = api.get("channels", "", 1, "part", "contentDetails", "id", channel);
        JSONArray items = response.optJSONArray("items");
        String id = items == null ? "" : YouTubeCatalog.object(items.optJSONObject(0),
                "contentDetails", "relatedPlaylists").optString("uploads");
        if (id.isEmpty()) throw new IOException("此频道未提供公开视频列表。");
        return id;
    }

    YouTubeGateway.Page uploads(String playlist, String cursor) throws IOException {
        return uploads(playlist, cursor, 50);
    }

    private YouTubeGateway.Page uploads(String playlist, String cursor, int limit) throws IOException {
        JSONObject response = api.get("playlistItems", cursor, limit, "part", "snippet,status,contentDetails", "playlistId", playlist);
        List<YouTubeGateway.Video> videos = new ArrayList<>();
        JSONArray items = response.optJSONArray("items");
        if (items != null) for (int i = 0; i < items.length(); i++) {
            JSONObject item = items.optJSONObject(i);
            if ("private".equals(YouTubeCatalog.object(item, "status").optString("privacyStatus"))) continue;
            JSONObject snippet = YouTubeCatalog.object(item, "snippet");
            String id = YouTubeCatalog.object(snippet, "resourceId").optString("videoId");
            String published = YouTubeCatalog.object(item, "contentDetails").optString("videoPublishedAt",
                    snippet.optString("publishedAt"));
            addVideo(videos, id, snippet, published);
        }
        return new YouTubeGateway.Page(videos, response.optString("nextPageToken"));
    }

    /** Each page covers the most recent four uploads of up to six subscribed channels. */
    YouTubeGateway.Page recentUploads(String cursor) throws IOException {
        Directory page = list(cursor, CHANNELS_PER_PAGE, "relevance");
        Set<String> ids = new LinkedHashSet<>();
        for (Channel channel : page.channels) ids.add(channel.id);
        List<YouTubeGateway.Video> merged = new ArrayList<>();
        if (!ids.isEmpty()) {
            JSONObject channels = api.get("channels", "", ids.size(), "part", "contentDetails", "id",
                    joinedChannelIds(ids));
            JSONArray items = channels.optJSONArray("items");
            Set<String> playlists = new LinkedHashSet<>();
            if (items != null) for (int i = 0; i < items.length(); i++) {
                String playlist = YouTubeCatalog.object(items.optJSONObject(i), "contentDetails", "relatedPlaylists").optString("uploads");
                if (!playlist.isEmpty()) playlists.add(playlist);
            }
            if (!playlists.isEmpty()) mergeUploads(playlists, merged);
        }
        String next = page.next.isEmpty() ? "" : YouTubeGateway.UPLOADS_CURSOR + page.next;
        return new YouTubeGateway.Page(merged, next, true);
    }

    private void mergeUploads(Set<String> playlists, List<YouTubeGateway.Video> merged) throws IOException {
        ExecutorService workers = Executors.newFixedThreadPool(Math.min(3, playlists.size()));
        List<Future<YouTubeGateway.Page>> pending = new ArrayList<>();
        try {
            for (String id : playlists) pending.add(workers.submit(() -> uploads(id, "", UPLOADS_PER_CHANNEL)));
            Set<String> seen = new LinkedHashSet<>();
            for (Future<YouTubeGateway.Page> result : pending) {
                try {
                    for (YouTubeGateway.Video video : result.get().videos) if (seen.add(video.id)) merged.add(video);
                } catch (ExecutionException e) {
                    Throwable cause = e.getCause();
                    if (cause instanceof ApiError && ((ApiError) cause).unavailablePlaylist()) continue;
                    if (cause instanceof IOException) throw (IOException) cause;
                    throw new IOException("无法载入订阅视频。", cause);
                }
            }
            Collections.sort(merged, (a, b) -> b.publishedAt.compareTo(a.publishedAt));
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
            throw new IOException("请求已取消。", e);
        } finally {
            for (Future<?> call : pending) call.cancel(true);
            workers.shutdownNow();
        }
    }

    private static String joinedChannelIds(Set<String> ids) {
        StringBuilder result = new StringBuilder();
        for (String id : ids) {
            if (result.length() > 0) result.append(',');
            result.append(id);
        }
        return result.toString();
    }

    YouTubeGateway.Page search(String query, String cursor) throws IOException {
        JSONObject response = api.get("search", cursor, 25, "part", "snippet", "type", "video", "q", query);
        List<YouTubeGateway.Video> videos = new ArrayList<>();
        JSONArray items = response.optJSONArray("items");
        if (items != null) for (int i = 0; i < items.length(); i++) {
            JSONObject item = items.optJSONObject(i);
            JSONObject snippet = YouTubeCatalog.object(item, "snippet");
            addVideo(videos, YouTubeCatalog.object(item, "id").optString("videoId"), snippet, snippet.optString("publishedAt"));
        }
        String next = response.optString("nextPageToken");
        return new YouTubeGateway.Page(videos, next.isEmpty() ? "" : YouTubeGateway.SEARCH_CURSOR + next);
    }

    private static void addVideo(List<YouTubeGateway.Video> videos, String id, JSONObject snippet, String published) {
        String title = snippet.optString("title");
        if (title.isEmpty() || !id.matches("[a-zA-Z0-9_-]{11}")) return;
        String thumb = YouTubeCatalog.object(snippet, "thumbnails", "medium").optString("url");
        if (thumb.isEmpty()) thumb = YouTubeCatalog.object(snippet, "thumbnails", "default").optString("url");
        videos.add(new YouTubeGateway.Video(id, title, snippet.optString("channelTitle"), thumb, published));
    }

    private static JSONObject get(GoogleTvAuth auth, String resource, String cursor, int limit, String... parameters) throws IOException {
        if (Thread.currentThread().isInterrupted()) throw new IOException("请求已取消。");
        String token = auth.accessToken();
        if (token.isEmpty()) throw new IOException(auth.hasOAuthClient() ? "请先登录 YouTube。" : GoogleTvAuth.UNAVAILABLE);
        StringBuilder url = new StringBuilder("https://youtube.googleapis.com/youtube/v3/")
                .append(resource).append("?maxResults=").append(limit);
        if (!cursor.isEmpty()) url.append("&pageToken=").append(URLEncoder.encode(cursor, "UTF-8"));
        for (int i = 0; i < parameters.length; i += 2)
            url.append('&').append(parameters[i]).append('=').append(URLEncoder.encode(parameters[i+1], "UTF-8"));
        try {
            return YouTubeHttp.getAuthorized(url.toString(), token);
        } catch (YouTubeHttp.Failure e) {
            ApiError denied = apiError(e);
            if (e.status != 401 || "youtubeSignupRequired".equals(denied.reason)) throw denied;
        }
        // Only the OAuth server's invalid_grant indicates the saved authorization was revoked.
        token = auth.accessToken(token);
        if (token.isEmpty()) throw new IOException("YouTube 账户已变更，请刷新。");
        try { return YouTubeHttp.getAuthorized(url.toString(), token); }
        catch (YouTubeHttp.Failure e) { throw apiError(e); }
    }

    static final class ApiError extends IOException {
        final int status;
        final String reason;
        ApiError(YouTubeHttp.Failure http, String reason, String message) {
            super(message, http);
            this.status = http.status;
            this.reason = reason;
        }
        boolean unavailablePlaylist() {
            return status == 404 || "playlistItemsNotAccessible".equals(reason) || "playlistForbidden".equals(reason);
        }
    }

    static ApiError apiError(YouTubeHttp.Failure http) {
        JSONObject error = YouTubeCatalog.object(http.body, "error");
        JSONArray errors = error.optJSONArray("errors");
        String reason = errors != null && errors.optJSONObject(0) != null ? errors.optJSONObject(0).optString("reason") : "";
        String message = "YouTube 数据接口返回 HTTP " + http.status + "。";
        if (http.status == 401) message = "Google 数据接口未接受此应用的授权。";
        if (http.status == 403) {
            if ("quotaExceeded".equals(reason) || "dailyLimitExceeded".equals(reason))
                message = "应用的 YouTube 数据配额已用完，请稍后再试。";
            else if ("accessNotConfigured".equals(reason))
                message = "应用的 Google 项目尚未启用 YouTube Data API v3。";
            else message = "YouTube 数据接口未允许此应用读取这项内容。";
        }
        if ("youtubeSignupRequired".equals(reason)) message = "此 Google 账号尚未关联可用的 YouTube 频道。";
        return new ApiError(http, reason, message);
    }
}
