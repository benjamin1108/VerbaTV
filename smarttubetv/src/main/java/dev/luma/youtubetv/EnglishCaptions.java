package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;
import org.xml.sax.Attributes;
import org.xml.sax.InputSource;
import org.xml.sax.SAXException;
import org.xml.sax.helpers.DefaultHandler;

import java.io.IOException;
import java.io.StringReader;
import java.net.URI;
import java.net.URISyntaxException;
import java.net.URLDecoder;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.regex.Matcher;
import java.util.regex.Pattern;
import javax.xml.parsers.ParserConfigurationException;
import javax.xml.parsers.SAXParserFactory;

final class EnglishCaptions {
    static final class Result {
        final List<CaptionCue> cues;
        final String kind, error;
        final int removedRollups;
        Result(List<CaptionCue> cues, String kind, String error) {
            this(cues, kind, error, 0);
        }
        Result(List<CaptionCue> cues, String kind, String error, int removedRollups) {
            this.cues = cues;
            this.kind = kind;
            this.error = error;
            this.removedRollups = removedRollups;
        }
        String cacheKind() {
            // 初翻读取全片上下文，旧轨中即使个别行相同，也可能沿用错位的翻译。
            return removedRollups == 0 ? kind : kind + "-speech-v1";
        }
    }

    interface Fetch { String text(String url) throws IOException; }

    static JSONArray tracks(JSONObject response) {
        JSONObject captions = response == null ? null : response.optJSONObject("captions");
        JSONObject renderer = captions == null ? null : captions.optJSONObject("playerCaptionsTracklistRenderer");
        return renderer == null ? null : renderer.optJSONArray("captionTracks");
    }

    static Result load(JSONObject response, Fetch fetch) { return loadTracks(tracks(response), fetch); }

    static Result loadTracks(JSONArray tracks, Fetch fetch) {
        boolean failed = false, manualFailed = false;
        Set<String> tried = new HashSet<>();
        for (boolean wantAsr : new boolean[]{false, true}) {
            for (int i = 0; tracks != null && i < tracks.length(); i++) {
                if (Thread.currentThread().isInterrupted()) return empty("英文字幕加载已取消");
                JSONObject item = tracks.optJSONObject(i);
                if (item == null) continue;
                String vss = item.optString("vssId", "").toLowerCase(Locale.ROOT);
                boolean asr = "asr".equalsIgnoreCase(item.optString("kind")) || vss.startsWith("a.");
                String lang = item.optString("languageCode", "");
                if (lang.isEmpty()) {
                    String[] parts = vss.split("\\.", -1);
                    if (parts.length > 1) lang = parts[1];
                }
                if (wantAsr != asr || !english(lang)) continue;
                try {
                    String url = captionUrl(item.optString("baseUrl", ""));
                    if (url == null || !tried.add(url)) continue;
                    List<CaptionCue> cues = parse(fetch.text(url), asr);
                    if (!cues.isEmpty()) {
                        String note = manualFailed && asr ? "人工英文字幕读取失败，已使用自动英文字幕"
                                : failed ? "已使用另一条英文字幕" : "";
                        return new Result(cues, asr ? "asr" : "manual", note);
                    }
                } catch (IOException ignored) {
                    // An unavailable track is tried only once. Other original English tracks are independent.
                }
                failed = true;
                if (!asr) manualFailed = true;
            }
        }
        return empty(failed ? "英文字幕暂时无法读取，请重试" : "");
    }

    private static Result empty(String error) {
        return new Result(Collections.emptyList(), "", error);
    }

    private static boolean english(String language) {
        String lang = language.toLowerCase(Locale.ROOT).replace('_', '-');
        return "en".equals(lang) || lang.startsWith("en-");
    }

    /** Keep signed parameters verbatim. Preserve an explicitly supplied wire format. */
    private static String captionUrl(String source) throws IOException {
        try {
            URI uri = new URI(source);
            String host = uri.getHost() == null ? "" : uri.getHost().toLowerCase(Locale.ROOT);
            boolean youtube = "youtube.com".equals(host) || host.endsWith(".youtube.com")
                    || "youtube-nocookie.com".equals(host) || host.endsWith(".youtube-nocookie.com");
            if (!"https".equalsIgnoreCase(uri.getScheme()) || !youtube || uri.getRawUserInfo() != null
                    || uri.getRawFragment() != null || (uri.getPort() != -1 && uri.getPort() != 443)
                    || !"/api/timedtext".equals(uri.getRawPath())) throw new IOException("无效的英文字幕地址");
            String query = uri.getRawQuery();
            boolean hasFormat = false;
            if (query != null) {
                for (String part : query.split("&")) {
                    String[] param = part.split("=", 2);
                    String name = URLDecoder.decode(param[0], "UTF-8");
                    if ("tlang".equalsIgnoreCase(name)) return null;
                    if ("lang".equalsIgnoreCase(name) && param.length == 2
                            && !english(URLDecoder.decode(param[1], "UTF-8"))) return null;
                    if ("fmt".equalsIgnoreCase(name)) hasFormat = true;
                }
            }
            if (hasFormat) return source;
            String separator = query == null ? "?" : query.isEmpty() ? "" : "&";
            return source + separator + "fmt=json3";
        } catch (URISyntaxException | IllegalArgumentException e) {
            throw new IOException("无效的英文字幕地址");
        }
    }

    private static final String VTT_CLOCK = "(?:[0-9]{1,11}:)?[0-5][0-9]:[0-5][0-9]\\.[0-9]{3}";
    private static final String VTT_SPACE = "[ \\t\\f]";
    // Settings follow the end timestamp. An unknown setting cannot invalidate that timestamp.
    private static final Pattern TIMING = Pattern.compile("^" + VTT_SPACE + "*(" + VTT_CLOCK + ")" + VTT_SPACE
            + "*-->" + VTT_SPACE + "*(" + VTT_CLOCK + ").*$", Pattern.DOTALL);
    private static final Pattern MARKUP = Pattern.compile("</?(?:b|i|u|c|v|lang|ruby|rt|font)(?:[.\\s][^<>]*)?>|<\\d[\\d:.]*>", Pattern.CASE_INSENSITIVE);
    private static final Pattern ENTITIES = Pattern.compile("&(amp|lt|gt|quot|apos|nbsp|#(?:[0-9]{1,7}|[xX][a-fA-F0-9]{1,6}));");
    private static final long MAX_TIME = Long.MAX_VALUE / 4;

    static List<CaptionCue> parse(String raw, boolean asr) throws IOException {
        if (raw == null || raw.length() > 8 * 1024 * 1024) throw new IOException("英文字幕为空或过大");
        String data = raw.trim();
        if (data.startsWith("\ufeff")) data = data.substring(1).trim();
        List<CaptionCue> lines = new ArrayList<>();
        if (data.startsWith("{")) parseJson(data, lines, asr);
        else if (data.startsWith("<")) parseXml(data, lines);
        else if (data.startsWith("WEBVTT")) parseVtt(raw, lines, asr);
        else throw new IOException("无法识别英文字幕格式");
        Collections.sort(lines, (a, b) -> Long.compare(a.startMs, b.startMs));
        List<CaptionCue> result = new ArrayList<>(lines.size());
        for (int i = 0; i < lines.size(); i++) {
            CaptionCue first = lines.get(i);
            long end = first.endMs;
            StringBuilder text = new StringBuilder(first.text);
            while (i + 1 < lines.size() && lines.get(i + 1).startMs == first.startMs) {
                CaptionCue sameTime = lines.get(++i);
                end = Math.max(end, sameTime.endMs);
                if (!sameTime.text.equals(lines.get(i - 1).text)) text.append('\n').append(sameTime.text);
            }
            long next = i + 1 < lines.size() ? lines.get(i + 1).startMs : MAX_TIME;
            if (end <= first.startMs) end = Math.min(first.startMs + 4000, next);
            if (asr) end = Math.min(end, next);
            result.add(end == first.endMs && text.length() == first.text.length() ? first
                    : new CaptionCue(first.startMs, end, text.toString()));
        }
        return result;
    }

    private static void parseJson(String data, List<CaptionCue> lines, boolean asr) throws IOException {
        try {
            JSONArray events = new JSONObject(data).getJSONArray("events");
            for (int i = 0; i < events.length(); i++) {
                JSONObject event = events.optJSONObject(i);
                JSONArray segs = event == null ? null : event.optJSONArray("segs");
                if (segs == null) continue;
                long start = event.optLong("tStartMs", -1), duration = event.optLong("dDurationMs", 0);
                if (start < 0 || start >= MAX_TIME) continue;
                long at = start;
                StringBuilder text = new StringBuilder();
                for (int j = 0; j < segs.length(); j++) {
                    JSONObject seg = segs.optJSONObject(j);
                    if (seg == null || seg.isNull("utf8")) continue;
                    String piece = seg.optString("utf8");
                    long offset = seg.optLong("tOffsetMs", -1);
                    if (asr && offset > at - start && offset < duration && duration < MAX_TIME
                            && !piece.trim().isEmpty() && !text.toString().trim().isEmpty()) {
                        add(lines, at, start + offset - at, text.toString());
                        text.setLength(0);
                        at = start + offset;
                    }
                    text.append(piece);
                }
                add(lines, at, duration - (at - start), text.toString());
            }
        } catch (JSONException e) { throw new IOException("英文字幕 JSON 格式有误"); }
    }

    private static void parseXml(String data, List<CaptionCue> lines) throws IOException {
        if (data.contains("<!DOCTYPE")) throw new IOException("不支持带有 DTD 的字幕");
        try {
            SAXParserFactory.newInstance().newSAXParser().parse(new InputSource(new StringReader(data)), new DefaultHandler() {
                String tag = "";
                long start, duration;
                final StringBuilder text = new StringBuilder();

                @Override public InputSource resolveEntity(String publicId, String systemId) throws SAXException {
                    throw new SAXException("Unexpected external entity");
                }
                @Override public void startElement(String uri, String local, String name, Attributes attrs) {
                    if ("p".equals(name) || "text".equals(name)) {
                        tag = name;
                        boolean legacy = "text".equals(name);
                        if (attrs.getValue("begin") != null) {
                            // SmartTube supplies TTML. Keep the original track's timing and format.
                            start = ttmlTime(attrs.getValue("begin"));
                            duration = attrs.getValue("end") == null ? ttmlTime(attrs.getValue("dur"))
                                    : ttmlTime(attrs.getValue("end")) - start;
                        } else {
                            start = time(attrs.getValue(legacy ? "start" : "t"), legacy);
                            duration = time(attrs.getValue(legacy ? "dur" : "d"), legacy);
                        }
                        text.setLength(0);
                    } else if ("br".equals(name) && !tag.isEmpty()) text.append('\n');
                }
                @Override public void characters(char[] chars, int offset, int length) {
                    if (!tag.isEmpty()) text.append(chars, offset, length);
                }
                @Override public void endElement(String uri, String local, String name) {
                    if (name.equals(tag)) {
                        add(lines, start, duration, text.toString());
                        tag = "";
                    }
                }
            });
        } catch (ParserConfigurationException | SAXException e) {
            throw new IOException("英文字幕 XML 格式有误");
        }
    }

    private static long ttmlTime(String value) {
        if (value == null) return -1;
        if (value.endsWith("ms")) return time(value.substring(0, value.length() - 2), false);
        if (value.endsWith("s")) return time(value.substring(0, value.length() - 1), true);
        String[] blocks = value.split(":", -1);
        if (blocks.length != 3) return -1;
        long hours = time(blocks[0], false), minutes = time(blocks[1], false);
        long secondsMs = time(blocks[2], true);
        if (hours < 0 || hours > 999999 || minutes < 0 || minutes >= 60 || secondsMs < 0 || secondsMs >= 60000) return -1;
        return (hours * 60 + minutes) * 60000 + secondsMs;
    }

    private static long time(String value, boolean seconds) {
        if (value == null) return -1;
        try {
            double n = Double.parseDouble(value) * (seconds ? 1000 : 1);
            return n >= 0 && n < MAX_TIME ? Math.round(n) : -1;
        } catch (NumberFormatException e) { return -1; }
    }

    private static final Pattern WORD_TIME = Pattern.compile("<(" + VTT_CLOCK + ")>");

    // Read the text and clock fields before normalizing for TV. A WebVTT block ends at
    // an empty row or a new timing marker. Whitespace itself is valid cue content.
    static final class VttBlocks {
        final String[] rows;
        private int next = 1;
        int from, until;
        long start, end;

        VttBlocks(String data) {
            if (data.startsWith("\ufeff")) data = data.substring(1);
            rows = data.replace("\r\n", "\n").replace('\r', '\n').replace('\0','\ufffd').split("\n",-1);
            if (!rows[0].equals("WEBVTT") && !rows[0].startsWith("WEBVTT ") && !rows[0].startsWith("WEBVTT\t"))
                next = rows.length;
        }

        boolean read() {
            while (next < rows.length) {
                String row = rows[next++];
                if (!row.contains("-->")) continue;
                Matcher time = TIMING.matcher(row);
                if (!time.matches()) continue;
                start = vttTime(time.group(1));
                end = vttTime(time.group(2));
                from = next;
                while (next < rows.length && !rows[next].isEmpty() && !rows[next].contains("-->")) next++;
                until = next;
                return true;
            }
            return false;
        }
    }

    private static void parseVtt(String data, List<CaptionCue> lines, boolean asr) {
        VttBlocks block = new VttBlocks(data);
        String previousLine = "";
        long previousEnd = -1;
        int possibleCarry = -1;
        while (block.read()) {
            long start = block.start, end = block.end;
            if (end <= start || end >= MAX_TIME) {
                previousLine = "";
                previousEnd = possibleCarry = -1;
                continue;
            }
            StringBuilder text = new StringBuilder();
            String lastLine = "";
            boolean adjacent = previousEnd >= 0 && Math.abs(start - previousEnd) <= 100;
            boolean restated = false;
            int before = lines.size(), nonEmpty = 0;
            for (int i=block.from; i<block.until; i++) {
                String row = block.rows[i];
                if (row.trim().isEmpty()) continue;
                nonEmpty++;
                String line = MARKUP.matcher(row).replaceAll("").trim();
                // An independently timed line is speech, even if a speaker repeats it verbatim.
                boolean sameTop = asr && i == block.from && adjacent && !line.isEmpty() && line.equals(previousLine)
                        && !WORD_TIME.matcher(row).find();
                if (sameTop && i + 1 < block.until && !block.rows[i+1].trim().isEmpty()) {
                    if (possibleCarry >= 0 && start == previousEnd)
                        lines.set(possibleCarry, CaptionCue.carried(lines.get(possibleCarry)));
                    continue;
                }
                restated = sameTop && start == previousEnd;
                if (text.length() > 0) text.append('\n');
                if (asr) {
                    Matcher times = WORD_TIME.matcher(row);
                    int cursor = 0;
                    while (times.find()) {
                        text.append(row, cursor, times.start());
                        long stamp = vttTime(times.group(1));
                        if (stamp > start && stamp < end && !MARKUP.matcher(text).replaceAll("").trim().isEmpty()) {
                            add(lines, start, stamp - start, text.toString());
                            start = stamp;
                            text.setLength(0);
                        }
                        cursor = times.end();
                    }
                    text.append(row, cursor, row.length());
                } else text.append(line);
                lastLine = line;
            }
            previousLine = lastLine;
            previousEnd = end;
            add(lines, start, end - start, text.toString());
            // For short answers or a turn marker we need corroboration on both sides:
            // previous body, matching hold with a blank lower row, then the next carried header.
            possibleCarry = restated && nonEmpty == 1 && block.until >= block.from+2
                    && end - block.start <= 80 && lines.size() == before + 1 ? before : -1;
        }
    }

    private static long vttTime(String stamp) {
        String[] parts = stamp.split("[:.]");
        long seconds = 0;
        for (int i = 0; i < parts.length - 1; i++) seconds = seconds * 60 + Long.parseLong(parts[i]);
        return seconds * 1000 + Long.parseLong(parts[parts.length - 1]);
    }

    private static void add(List<CaptionCue> lines, long start, long duration, String raw) {
        if (start < 0 || start >= MAX_TIME || raw.trim().isEmpty()) return;
        Matcher entities = ENTITIES.matcher(MARKUP.matcher(raw).replaceAll(""));
        StringBuffer text = new StringBuffer();
        while (entities.find()) {
            String entity = entities.group(1);
            String decoded;
            switch (entity) {
                case "amp": decoded = "&"; break;
                case "lt": decoded = "<"; break;
                case "gt": decoded = ">"; break;
                case "quot": decoded = "\""; break;
                case "apos": decoded = "'"; break;
                case "nbsp": decoded = " "; break;
                default:
                    boolean hex = entity.charAt(1) == 'x' || entity.charAt(1) == 'X';
                    int cp = Integer.parseInt(entity.substring(hex ? 2 : 1), hex ? 16 : 10);
                    decoded = Character.isValidCodePoint(cp) ? new String(Character.toChars(cp)) : "";
            }
            entities.appendReplacement(text, Matcher.quoteReplacement(decoded));
        }
        entities.appendTail(text);
        String clean = text.toString().trim();
        if (!clean.isEmpty()) lines.add(new CaptionCue(start,
                duration > 0 && duration < MAX_TIME ? start + duration : start, clean));
    }
}
