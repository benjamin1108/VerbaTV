package dev.luma.youtubetv;

import android.content.Context;
import androidx.media3.common.MediaItem;
import androidx.media3.common.MimeTypes;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.IOException;
import java.net.URI;
import java.util.Collections;
import java.util.List;

/** Native client for the browse, search and player surfaces used by YouTube's TV interface. */
public final class YouTubeGateway {
    static final String USER_AGENT = "Mozilla/5.0 (Linux; Android TV) AppleWebKit/537.36 VerbaTV/0.1";
    private static final String API = "https://www.youtube.com/youtubei/v1/";
    private static final String TV_VERSION = "7.20261209.00.00";
    static final String UPLOADS_CURSOR = "subscriptions-v3:";
    static final String SEARCH_CURSOR = "search-v3:";
    private static YouTubeGateway instance;
    private final GoogleTvAuth auth;
    final SubscriptionChannels channels;
    private Page firstUploadsPage;
    private long firstUploadsAt;
    private int accountGeneration;

    private YouTubeGateway(Context context) {
        auth = new GoogleTvAuth(context.getApplicationContext());
        channels = new SubscriptionChannels(auth);
    }
    public static synchronized YouTubeGateway get(Context context) {
        if (instance == null) instance = new YouTubeGateway(context);
        return instance;
    }

    public static final class Login {
        public final String code, url, deviceCode;
        public final int expiresInSeconds;
        public volatile int intervalSeconds;
        Login(String code, String url, String deviceCode, int intervalSeconds, int expiresInSeconds) {
            this.code = code; this.url = url; this.deviceCode = deviceCode;
            this.intervalSeconds = intervalSeconds; this.expiresInSeconds = expiresInSeconds;
        }
    }

    public static final class Video {
        public final String id, title, channel, thumbnail;
        final String publishedAt;
        Video(String id, String title, String channel, String thumbnail) {
            this(id, title, channel, thumbnail, "");
        }
        Video(String id, String title, String channel, String thumbnail, String publishedAt) {
            this.id = id; this.title = title; this.channel = channel; this.thumbnail = thumbnail;
            this.publishedAt = publishedAt;
        }
    }

    public static final class Page {
        public final List<Video> videos;
        public final String continuation;
        public final boolean subscriptionUploads;
        Page(List<Video> videos, String continuation) {
            this(videos, continuation, false);
        }
        Page(List<Video> videos, String continuation, boolean subscriptionUploads) {
            this.videos = Collections.unmodifiableList(videos);
            this.continuation = continuation;
            this.subscriptionUploads = subscriptionUploads;
        }
    }

    public static final class Playback {
        public final MediaItem mediaItem, audioItem;
        private final JSONArray captionTracks;
        Playback(MediaItem mediaItem, MediaItem audioItem, JSONArray captionTracks) {
            this.mediaItem = mediaItem;
            this.audioItem = audioItem;
            this.captionTracks = captionTracks;
        }

        EnglishCaptions.Result loadCaptions() {
            return EnglishCaptions.loadTracks(captionTracks, YouTubeHttp::getText);
        }
    }

    public boolean signedIn() { return auth.signedIn(); }
    public boolean hasOAuthClient() { return auth.hasOAuthClient(); }
    public void signOut() throws IOException {
        auth.signOut();
        clearFeedCache();
    }
    public Login beginLogin() throws IOException { return auth.beginLogin(); }
    public void cancelLogin() { auth.cancelLogin(); }
    public boolean pollLogin(Login login) throws IOException {
        if (!auth.pollLogin(login)) return false;
        clearFeedCache();
        return true;
    }

    private synchronized void clearFeedCache() {
        accountGeneration++;
        firstUploadsPage = null;
    }

    public Page feedPage(boolean subscriptions, String cursor) throws IOException {
        if (subscriptions && !signedIn()) throw new IOException(hasOAuthClient() ? "请先登录 YouTube 账户以查看订阅。" : GoogleTvAuth.UNAVAILABLE);
        if (cursor.startsWith(UPLOADS_CURSOR)) return channels.recentUploads(cursor.substring(UPLOADS_CURSOR.length()));
        JSONObject request = new JSONObject();
        put(request, cursor.isEmpty() ? "browseId" : "continuation",
                cursor.isEmpty() ? (subscriptions ? "FEsubscriptions" : "FEwhat_to_watch") : cursor);
        try {
            Page page = YouTubeCatalog.parse(call("browse", request));
            if (!cursor.isEmpty() || !signedIn() || !page.videos.isEmpty() || !page.continuation.isEmpty()) return page;
        } catch (TvAccessDenied e) {
            if (!e.authenticated || !cursor.isEmpty()) throw e;
        }
        return firstUploads();
    }

    private Page firstUploads() throws IOException {
        int generation;
        synchronized (this) {
            generation = accountGeneration;
            if (firstUploadsPage != null && System.nanoTime() - firstUploadsAt < 120_000_000_000L) return firstUploadsPage;
        }
        Page page = channels.recentUploads("");
        synchronized (this) {
            if (accountGeneration != generation) throw new IOException("YouTube 账户已变更，请刷新。");
            firstUploadsPage = page;
            firstUploadsAt = System.nanoTime();
        }
        return page;
    }

    public Page searchPage(String query, String cursor) throws IOException {
        if (cursor.startsWith(SEARCH_CURSOR)) return channels.search(query, cursor.substring(SEARCH_CURSOR.length()));
        JSONObject request = new JSONObject();
        put(request, cursor.isEmpty() ? "query" : "continuation", cursor.isEmpty() ? query.trim() : cursor);
        try {
            return YouTubeCatalog.parse(call("search", request));
        } catch (TvAccessDenied e) {
            if (!e.authenticated || !cursor.isEmpty()) throw e;
            return channels.search(query, "");
        }
    }

    public Playback playback(String id) throws IOException {
        JSONObject response = playerResponse(id);
        MediaItem[] items = mediaItems(YouTubeCatalog.object(response, "streamingData"));
        return new Playback(items[0], items[1], EnglishCaptions.tracks(response));
    }

    EnglishCaptions.Result refreshCaptions(String id) throws IOException {
        return EnglishCaptions.load(playerResponse(id));
    }

    private JSONObject playerResponse(String id) throws IOException {
        if (!id.matches("[a-zA-Z0-9_-]{11}")) throw new IOException("无效的视频编号。");
        JSONObject request = new JSONObject();
        put(request, "videoId", id);
        JSONObject response = call("player", request);
        JSONObject status = YouTubeCatalog.object(response, "playabilityStatus");
        if (!"OK".equals(status.optString("status"))) {
            String reason = status.optString("reason");
            if ("LOGIN_REQUIRED".equals(status.optString("status"))) {
                if (!hasOAuthClient()) throw new IOException("YouTube 要求登录才能播放此视频。" + GoogleTvAuth.UNAVAILABLE);
                throw new IOException(signedIn() ? "已登录。YouTube 未向此应用提供该视频的播放权限。" : "YouTube 要求登录。请返回首页，在「登录」中授权后重试。");
            }
            throw new IOException(reason.isEmpty() ? "YouTube 暂未允许播放这部视频。" : reason);
        }
        String returnedId = YouTubeCatalog.object(response, "videoDetails").optString("videoId", id);
        if (!id.equals(returnedId)) throw new IOException("视频信息已更新，请重新打开。");
        return response;
    }

    static MediaItem[] mediaItems(JSONObject streams) throws IOException {
        String hls = streams.optString("hlsManifestUrl"), dash = streams.optString("dashManifestUrl");
        if (isMediaUrl(hls)) return new MediaItem[]{media(hls, MimeTypes.APPLICATION_M3U8), null};
        if (isMediaUrl(dash)) return new MediaItem[]{media(dash, MimeTypes.APPLICATION_MPD), null};
        JSONObject video = best(streams.optJSONArray("adaptiveFormats"), "video/");
        JSONObject audio = best(streams.optJSONArray("adaptiveFormats"), "audio/");
        JSONObject muxed = best(streams.optJSONArray("formats"), "video/");
        if (video != null && audio != null && (muxed == null || video.optInt("height") > muxed.optInt("height"))) {
            return new MediaItem[]{format(video), format(audio)};
        }
        if (muxed != null) return new MediaItem[]{format(muxed), null};
        throw new IOException("YouTube 未为此视频提供可直接播放的媒体地址。");
    }

    private static JSONObject best(JSONArray formats, String prefix) {
        JSONObject best = null;
        if (formats != null) for (int i = 0; i < formats.length(); i++) {
            JSONObject f = formats.optJSONObject(i);
            if (f == null || !isMediaUrl(f.optString("url")) || !f.optString("mimeType").startsWith(prefix)
                    || f.has("drmFamilies") || f.has("licenseInfos")) continue;
            if (best == null || preferred(f, best)) best = f;
        }
        return best;
    }

    private static boolean preferred(JSONObject candidate, JSONObject current) {
        boolean original = YouTubeCatalog.object(candidate, "audioTrack").optBoolean("audioIsDefault");
        boolean currentOriginal = YouTubeCatalog.object(current, "audioTrack").optBoolean("audioIsDefault");
        if (original != currentOriginal) return original;
        // Direct streams cannot adapt. Favor a decoder-friendly size on first-generation TV hardware.
        int height = candidate.optInt("height"), currentHeight = current.optInt("height");
        if ((height <= 1080) != (currentHeight <= 1080)) return height <= 1080;
        if (height != currentHeight) return height > currentHeight;
        boolean mp4 = candidate.optString("mimeType").contains("/mp4");
        if (mp4 != current.optString("mimeType").contains("/mp4")) return mp4;
        return candidate.optLong("bitrate") > current.optLong("bitrate");
    }

    private static MediaItem format(JSONObject format) {
        return media(format.optString("url"), format.optString("mimeType").split(";", 2)[0]);
    }
    private static MediaItem media(String url, String type) {
        return new MediaItem.Builder().setUri(url).setMimeType(type).build();
    }
    private static boolean isMediaUrl(String value) {
        try {
            URI uri = URI.create(value);
            String host = uri.getHost();
            return "https".equals(uri.getScheme()) && host != null && uri.getRawUserInfo() == null
                    && (host.equals("youtube.com") || host.endsWith(".youtube.com")
                        || host.equals("googlevideo.com") || host.endsWith(".googlevideo.com"));
        } catch (IllegalArgumentException ignored) { return false; }
    }

    private static final class TvAccessDenied extends IOException {
        final boolean authenticated;
        TvAccessDenied(boolean authenticated, YouTubeHttp.Failure cause) {
            super(authenticated ? "YouTube 电视接口未向此应用开放这项内容。" : "YouTube 未允许访客访问此内容。", cause);
            this.authenticated = authenticated;
        }
    }

    private JSONObject call(String method, JSONObject request) throws IOException {
        JSONObject client = new JSONObject(), context = new JSONObject();
        put(client, "clientName", "TVHTML5");
        put(client, "clientVersion", TV_VERSION);
        put(client, "hl", "zh-CN");
        put(context, "client", client);
        put(request, "context", context);
        String token = auth.accessToken();
        try {
            JSONObject response = YouTubeHttp.post(API + method + "?prettyPrint=false", request, token);
            JSONArray alerts = response.optJSONArray("alerts");
            if (alerts != null) for (int i = 0; i < alerts.length(); i++) {
                JSONObject alert = YouTubeCatalog.object(alerts.optJSONObject(i), "alertRenderer");
                if ("ERROR".equals(alert.optString("type"))) {
                    String message = YouTubeCatalog.text(YouTubeCatalog.object(alert, "text"));
                    throw new IOException(message.isEmpty() ? "YouTube 无法打开此页面。" : message);
                }
            }
            return response;
        } catch (YouTubeHttp.Failure e) {
            if (e.status == 401 || e.status == 403) throw new TvAccessDenied(!token.isEmpty(), e);
            throw e;
        }
    }

    private static void put(JSONObject obj, String key, Object value) throws IOException {
        try { obj.put(key, value); }
        catch (JSONException e) { throw new IOException("无法生成请求。", e); }
    }
}
