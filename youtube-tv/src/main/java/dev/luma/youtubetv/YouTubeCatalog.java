package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;

import java.util.ArrayList;
import java.util.Iterator;
import java.util.LinkedHashMap;

/** Parses the cards on a browse/search surface, excluding menu commands and promotional shelves. */
final class YouTubeCatalog {
    private final LinkedHashMap<String, YouTubeGateway.Video> videos = new LinkedHashMap<>();
    private String next = "";
    private int nextDepth = Integer.MAX_VALUE;

    static YouTubeGateway.Page parse(JSONObject response) {
        YouTubeCatalog catalog = new YouTubeCatalog();
        for (String key : new String[]{"contents", "continuationContents", "onResponseReceivedActions",
                "onResponseReceivedCommands", "onResponseReceivedEndpoints"}) {
            catalog.walk(response.opt(key), 0);
        }
        return new YouTubeGateway.Page(new ArrayList<>(catalog.videos.values()), catalog.next);
    }

    private void walk(Object value, int depth) {
        if (depth > 65 || videos.size() >= 240) return;
        if (value instanceof JSONArray) {
            JSONArray list = (JSONArray) value;
            for (int i = 0; i < list.length(); i++) walk(list.opt(i), depth + 1);
        } else if (value instanceof JSONObject) {
            JSONObject obj = (JSONObject) value;
            Iterator<String> keys = obj.keys();
            while (keys.hasNext()) {
                String key = keys.next();
                JSONObject item = obj.optJSONObject(key);
                if ("lockupViewModel".equals(key) && item != null) {
                    if ("LOCKUP_CONTENT_TYPE_VIDEO".equals(item.optString("contentType"))) {
                        JSONObject info = object(item, "metadata", "lockupMetadataViewModel");
                        JSONArray rows = object(info, "metadata", "contentMetadataViewModel").optJSONArray("metadataRows");
                        String channel = "";
                        if (rows != null && rows.length() > 0 && rows.optJSONObject(0) != null) {
                            JSONArray parts = rows.optJSONObject(0).optJSONArray("metadataParts");
                            if (parts != null && parts.optJSONObject(0) != null)
                                channel = text(object(parts.optJSONObject(0), "text"));
                        }
                        add(item.optString("contentId"), text(object(info, "title")), channel,
                                object(item, "contentImage", "thumbnailViewModel", "image").optJSONArray("sources"));
                    }
                } else if (item != null && ("videoRenderer".equals(key) || "gridVideoRenderer".equals(key)
                        || "compactVideoRenderer".equals(key) || "videoWithContextRenderer".equals(key))) {
                    String channel = text(object(item, "ownerText"));
                    if (channel.isEmpty()) channel = text(object(item, "shortBylineText"));
                    add(item.optString("videoId"), text(object(item, "title")), channel,
                            object(item, "thumbnail").optJSONArray("thumbnails"));
                } else if ("tileRenderer".equals(key) && item != null) {
                    JSONObject meta = object(item, "metadata", "tileMetadataRenderer");
                    JSONArray lines = meta.optJSONArray("linesOfMetadata");
                    JSONArray parts = lines == null ? null : object(lines.optJSONObject(0), "lineRenderer").optJSONArray("items");
                    String channel = parts == null ? "" : text(object(parts.optJSONObject(0), "lineItemRenderer", "text"));
                    add(object(item, "onSelectCommand", "watchEndpoint").optString("videoId"),
                            text(object(meta, "title")), channel,
                            object(item, "header", "tileHeaderRenderer", "thumbnail").optJSONArray("thumbnails"));
                } else if ("continuationItemRenderer".equals(key) && item != null) {
                    remember(object(item, "continuationEndpoint", "continuationCommand").optString("token"), depth);
                } else if ("nextContinuationData".equals(key) && item != null) {
                    remember(item.optString("continuation"), depth);
                } else if (!key.equals("rendererContext") && !key.equals("menu") && !key.equals("trackingParams")
                        && !key.equals("adSlotRenderer") && !key.equals("promotedSparklesWebRenderer")
                        && !key.equals("promotedVideoRenderer")) {
                    walk(obj.opt(key), depth + 1);
                }
            }
        }
    }

    private void remember(String token, int depth) {
        if (!token.isEmpty() && depth < nextDepth) {
            next = token;
            nextDepth = depth;
        }
    }

    private void add(String id, String title, String channel, JSONArray images) {
        if (!id.matches("[a-zA-Z0-9_-]{11}") || title.isEmpty() || videos.containsKey(id)) return;
        String thumb = "";
        int best = -1;
        if (images != null) for (int i = 0; i < images.length(); i++) {
            JSONObject image = images.optJSONObject(i);
            if (image == null) continue;
            String url = image.optString("url");
            int width = image.optInt("width");
            if (url.startsWith("//")) url = "https:" + url;
            if (url.startsWith("https://") && (best < 0 || width > best && (width <= 800 || best < 320))) {
                thumb = url;
                best = width;
            }
        }
        videos.put(id, new YouTubeGateway.Video(id, title, channel, thumb));
    }

    static JSONObject object(JSONObject obj, String... path) {
        for (String key : path) {
            if (obj == null) break;
            obj = obj.optJSONObject(key);
        }
        return obj == null ? new JSONObject() : obj;
    }

    static String text(JSONObject node) {
        String value = node.optString("content", node.optString("simpleText"));
        if (!value.isEmpty()) return value;
        JSONArray runs = node.optJSONArray("runs");
        StringBuilder text = new StringBuilder();
        if (runs != null) for (int i = 0; i < runs.length(); i++) {
            JSONObject run = runs.optJSONObject(i);
            if (run != null) text.append(run.optString("text"));
        }
        return text.toString();
    }
}
