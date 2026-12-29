package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import java.io.IOException;
import java.util.Arrays;
import java.util.HashMap;
import java.util.Map;
import java.util.concurrent.atomic.AtomicInteger;

/** Official Data API responses used when the TV surface rejects a signed-in third-party client. */
public final class SubscriptionFeedChecks {
    private static final String FIRST = "firstVideo1", SECOND = "secondVideo", PRIVATE = "privateVid1";

    private static JSONObject fields(Object... pairs) throws JSONException {
        JSONObject out = new JSONObject();
        for (int i = 0; i < pairs.length; i += 2) out.put((String) pairs[i], pairs[i+1]);
        return out;
    }

    private static JSONObject item(String id, String time, String privacy) throws JSONException {
        return fields("snippet", fields("resourceId", fields("videoId", id), "title", "Title " + id,
                        "channelTitle", "Channel", "thumbnails", fields("medium", fields("url", "https://example.test/thumb"))),
                "contentDetails", fields("videoPublishedAt", time), "status", fields("privacyStatus", privacy));
    }

    private static JSONObject channel(String id) throws JSONException {
        return fields("snippet", fields("resourceId", fields("channelId", id), "title", id));
    }
    private static JSONObject playlist(String id) throws JSONException {
        return fields("contentDetails", fields("relatedPlaylists", fields("uploads", id)));
    }
    private static SubscriptionChannels.ApiError error(int status, String reason) throws JSONException {
        JSONObject body = fields("error", fields("errors", new JSONArray().put(fields("reason", reason))));
        return SubscriptionChannels.apiError(new YouTubeHttp.Failure(status, body));
    }
    private static void require(boolean ok, String why) {
        if (!ok) throw new AssertionError(why);
    }

    public static void main(String[] args) throws Exception {
        AtomicInteger batchCalls = new AtomicInteger(), reads = new AtomicInteger();
        SubscriptionChannels source = new SubscriptionChannels((resource, cursor, limit, pairs) -> {
            Map<String, String> query = new HashMap<>();
            for (int i = 0; i < pairs.length; i += 2) query.put(pairs[i], pairs[i+1]);
            try {
                switch (resource) {
                    case "subscriptions":
                        require("true".equals(query.get("mine")) && limit <= 6, "own subscriptions, bounded batch");
                        if (!cursor.isEmpty()) {
                            require(cursor.equals("NEXT"), "opaque API token");
                            return fields("items", new JSONArray());
                        }
                        return fields("nextPageToken", "NEXT", "items", new JSONArray().put(channel("A"))
                                .put(channel("B")).put(channel("A")).put(channel("C")));
                    case "channels":
                        batchCalls.incrementAndGet();
                        require(query.get("id").equals("A,B,C"), "one batched lookup with deduplicated channel IDs");
                        return fields("items", new JSONArray().put(playlist("PA")).put(playlist("PB")).put(playlist("PC")));
                    case "playlistItems":
                        reads.incrementAndGet();
                        require(limit <= 4 && cursor.isEmpty(), "bounded recent uploads per channel");
                        if (query.get("playlistId").equals("PC")) throw error(404, "playlistNotFound");
                        JSONArray uploads = new JSONArray().put(item(FIRST, "2025-08-01T00:00:00Z", "public"));
                        if (query.get("playlistId").equals("PB"))
                            uploads.put(item(SECOND, "2025-11-01T00:00:00Z", "public"))
                                    .put(item(PRIVATE, "2025-12-01T00:00:00Z", "private"));
                        return fields("items", uploads);
                    case "search":
                        require("video".equals(query.get("type")) && "nature".equals(query.get("q")), "official video search");
                        if (!cursor.isEmpty()) {
                            require("S2".equals(cursor), "official search continuation");
                            return fields("items", new JSONArray());
                        }
                        return fields("items", new JSONArray().put(fields("id", fields("videoId", SECOND),
                                "snippet", fields("title", "Nature", "channelTitle", "Channel"))), "nextPageToken", "S2");
                    default: throw new AssertionError("Unexpected API resource " + resource);
                }
            } catch (JSONException e) { throw new IOException(e); }
        });
        YouTubeGateway.Page page = source.recentUploads("");
        require(page.subscriptionUploads && page.continuation.equals(YouTubeGateway.UPLOADS_CURSOR + "NEXT"),
                "accurate source and continuation for alternate feed");
        require(batchCalls.get() == 1 && reads.get() == 3, "one channel lookup and one read per playlist");
        require(page.videos.size() == 2 && page.videos.get(0).id.equals(SECOND) && page.videos.get(1).id.equals(FIRST),
                "public videos, newest first, with duplicates and unavailable playlists removed");
        require(source.recentUploads("NEXT").continuation.isEmpty() && reads.get() == 3,
                "final empty page ends without extra reads");
        YouTubeGateway.Page search = source.search("nature", "");
        require(!search.subscriptionUploads && search.videos.get(0).id.equals(SECOND) &&
                search.continuation.equals(YouTubeGateway.SEARCH_CURSOR + "S2") &&
                source.search("nature", "S2").continuation.isEmpty(), "search pagination remains on official API");
        for (String reason : Arrays.asList("quotaExceeded", "accessNotConfigured", "insufficientPermissions")) {
            SubscriptionChannels.ApiError denied = error(403, reason);
            require(!denied.unavailablePlaylist() && !denied.getMessage().contains("重新登录"),
                    "publisher/quota errors do not expire the account or hide a failed feed");
        }
        require(error(401, "youtubeSignupRequired").getMessage().contains("频道"),
                "account without a YouTube channel remains signed in");
        System.out.println("Subscription upload and authorized search fallback checks passed.");
    }
}
