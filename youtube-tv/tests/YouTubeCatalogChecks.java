package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;

public final class YouTubeCatalogChecks {
    private static JSONObject node(String key, Object value) throws Exception {
        return new JSONObject().put(key, value);
    }

    public static void main(String[] args) throws Exception {
        JSONObject info = node("title", node("content", "Studio session"));
        info.put("metadata", node("contentMetadataViewModel", node("metadataRows", new JSONArray().put(
                node("metadataParts", new JSONArray().put(node("text", node("content", "Studio channel"))))))));
        JSONObject card = node("contentId", "abcdefghijk").put("contentType", "LOCKUP_CONTENT_TYPE_VIDEO")
                .put("metadata", node("lockupMetadataViewModel", info))
                .put("contentImage", node("thumbnailViewModel", node("image", node("sources", new JSONArray()
                        .put(node("url", "https://i.ytimg.com/medium").put("width", 480))))));
        JSONObject desktop = node("videoId", "9876543210a")
                .put("title", node("runs", new JSONArray().put(node("text", "Second"))));
        JSONArray cards = new JSONArray()
                .put(node("lockupViewModel", card))
                .put(node("lockupViewModel", card))
                .put(node("lockupViewModel", node("contentType", "LOCKUP_CONTENT_TYPE_CHANNEL").put("contentId", "UC123")))
                .put(node("videoRenderer", desktop))
                .put(node("adSlotRenderer", node("videoRenderer", node("videoId", "ad_unit_123")
                        .put("title", node("content", "Ad")))))
                .put(node("continuationItemRenderer", node("continuationEndpoint",
                        node("continuationCommand", node("token", "next-page")))));
        JSONObject search = node("contents", node("sectionListRenderer", node("contents", cards)));
        YouTubeGateway.Page first = YouTubeCatalog.parse(search);
        if (first.videos.size() != 2 || !"next-page".equals(first.continuation)) {
            throw new AssertionError("Card deduplication, filtering or continuation failed");
        }
        YouTubeGateway.Video video = first.videos.get(0);
        if (!video.id.equals("abcdefghijk") || !video.title.equals("Studio session")
                || !video.channel.equals("Studio channel") || !video.thumbnail.endsWith("/medium")) {
            throw new AssertionError("TV video metadata mismatch");
        }
        JSONObject next = node("continuationContents", node("gridContinuation", node("items", cards)));
        if (!YouTubeCatalog.parse(next).videos.get(1).title.equals("Second")) {
            throw new AssertionError("Continuation items not decoded");
        }
        if (!YouTubeCatalog.parse(new JSONObject()).videos.isEmpty()) throw new AssertionError("Empty home");
        System.out.println("YouTube catalog checks passed.");
    }
}
