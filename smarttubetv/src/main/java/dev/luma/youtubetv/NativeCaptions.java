package dev.luma.youtubetv;

import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.util.Log;
import android.view.View;
import android.widget.TextView;
import android.widget.Toast;

import com.google.android.exoplayer2.upstream.DataSource;
import com.google.android.exoplayer2.upstream.DataSpec;
import com.liskovsoft.mediaserviceinterfaces.data.MediaItemFormatInfo;
import com.liskovsoft.mediaserviceinterfaces.data.MediaSubtitle;
import com.liskovsoft.smartyoutubetv2.common.app.views.PlaybackView;
import com.liskovsoft.smartyoutubetv2.common.exoplayer.ExoMediaSourceFactory;
import com.liskovsoft.smartyoutubetv2.tv.R;

import com.liskovsoft.smartyoutubetv2.common.misc.MediaServiceManager;
import com.liskovsoft.mediaserviceinterfaces.oauth.Account;
import org.json.JSONArray;
import org.json.JSONException;
import org.json.JSONObject;

import java.io.ByteArrayOutputStream;
import java.io.IOException;
import java.io.InterruptedIOException;
import java.nio.charset.StandardCharsets;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

/** One instance per full-screen player view. All player calls and view state stay on the main thread. */
public final class NativeCaptions implements AutoCloseable, MediaServiceManager.AccountChangeListener {
    private CaptionStyle style;
    private final PlaybackView player;
    private final Context app;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final View overlay, original;
    private final TextView english, translated;
    private final CaptionTranslator translator;
    private final ExecutorService loader = Executors.newSingleThreadExecutor();
    private final Runnable tick = this::render;
    private Future<?> request;
    private String videoId;
    private MediaItemFormatInfo source;
    private boolean resumed, bilingual, firstTranslation;
    private int generation;
    private String status = "";

    public NativeCaptions(View root, PlaybackView player) {
        this.player = player;
        app = root.getContext().getApplicationContext();
        translator = new CaptionTranslator(app);
        overlay = root.findViewById(R.id.verba_captions);
        original = root.findViewById(R.id.leanback_subtitles);
        english = root.findViewById(R.id.verba_source);
        translated = root.findViewById(R.id.verba_translation);
        MediaServiceManager.instance().addAccountListener(this);
    }

    @Override public void onAccountChanged(Account account) {
        ui.post(() -> {
            if (resumed && source != null) load();
        });
    }

    public void select(String id) {
        if (TextUtils.equals(videoId, id)) return;
        cancel();
        source = null;
        videoId = id;
    }

    public void bind(String id, MediaItemFormatInfo info) {
        if (id == null || (info.getVideoId() != null && !id.equals(info.getVideoId()))) return;
        select(id);
        source = info;
        if (resumed) load();
    }

    public void resume() {
        if (resumed) return;
        resumed = true;
        if (source != null) load();
    }

    public void stop() {
        resumed = false;
        cancel();
    }

    private void cancel() {
        generation++;
        ui.removeCallbacks(tick);
        if (request != null) request.cancel(true);
        request = null;
        translator.clear();
        original.setAlpha(1f);
        overlay.setVisibility(View.GONE);
        setText(english, "");
        setText(translated, "");
        style = null;
        status = "";
        firstTranslation = false;
    }

    private void load() {
        cancel();
        final int epoch = generation;
        final MediaItemFormatInfo info = source;
        request = loader.submit(() -> {
            TranslationSettings settings;
            CaptionStyle loadedStyle;
            try {
                settings = TranslationSettings.load(app);
                loadedStyle = CaptionStyle.load(app, settings.accountId);
                settings.requireCurrent();
            } catch (IOException e) {
                notice(epoch, "无法读取 AI 字幕设置，请重新保存");
                return;
            }
            if (TranslationSettings.OFF.equals(settings.mode) || !settings.isConfigured()) return;
            try {
                JSONArray candidates = asTracks(info.getSubtitles());
                EnglishCaptions.Result track = EnglishCaptions.loadTracks(candidates, this::fetch);
                if (Thread.currentThread().isInterrupted()) return;
                if (track.cues.isEmpty()) {
                    notice(epoch, track.error.isEmpty() ? "本视频没有可翻译的英文字幕" : track.error);
                    return;
                }
                ui.post(() -> {
                    if (generation != epoch) return;
                    style = loadedStyle;
                    style.apply(overlay, english, translated, 1f);
                    bilingual = TranslationSettings.BILINGUAL.equals(settings.mode);
                    translator.setTrack(videoId, track.kind, track.cues, settings);
                    Log.i("VerbaCaptions", "English " + track.kind + ", cues=" + track.cues.size());
                    original.setAlpha(0f);
                    render();
                });
            } catch (JSONException | RuntimeException failure) {
                // Never log the signed URL, the subtitle text, or a provider response.
                notice(epoch, "英文字幕加载失败，已保留播放器原字幕");
            }
        });
    }

    private void notice(int epoch, String message) {
        ui.post(() -> {
            if (generation == epoch) Toast.makeText(app, message, Toast.LENGTH_SHORT).show();
        });
    }

    private static JSONArray asTracks(List<MediaSubtitle> subtitles) throws JSONException {
        JSONArray tracks = new JSONArray();
        if (subtitles == null) return tracks;
        for (MediaSubtitle sub : subtitles) {
            if (sub == null || Thread.currentThread().isInterrupted()) break;
            String lang = sub.getLanguageCode();
            // Avoid generating URLs for the many synthetic, auto-translated tracks.
            if (lang != null && !lang.isEmpty() && !lang.regionMatches(true, 0, "en", 0, 2)) continue;
            tracks.put(new JSONObject().put("languageCode", lang).put("vssId", sub.getVssId())
                    .put("kind", sub.getType()).put("baseUrl", sub.getBaseUrl()));
        }
        return tracks;
    }

    private String fetch(String url) throws IOException {
        DataSource data = new ExoMediaSourceFactory(app).createCaptionSource();
        try {
            int limit = 8 * 1024 * 1024;
            long size = data.open(new DataSpec(Uri.parse(url)));
            if (size > limit) throw new IOException("字幕文件过大");
            ByteArrayOutputStream bytes = new ByteArrayOutputStream();
            byte[] buffer = new byte[16384];
            int n;
            while ((n = data.read(buffer, 0, buffer.length)) != -1) {
                if (Thread.currentThread().isInterrupted()) throw new InterruptedIOException();
                if (bytes.size() + n > limit) throw new IOException("字幕文件过大");
                bytes.write(buffer, 0, n);
            }
            return new String(bytes.toByteArray(), StandardCharsets.UTF_8);
        } finally {
            data.close();
        }
    }

    private void render() {
        if (!resumed || source == null) return;
        long now = player.getPositionMs();
        if (now >= 0) {
            CaptionTranslator.Frame frame = translator.update(now);
            boolean hasTranslation = !frame.translation.isEmpty();
            setText(english, bilingual || !hasTranslation ? frame.source : "");
            setText(translated, frame.translation);
            boolean visible = !frame.source.isEmpty() && !player.isSuggestionsShown();
            overlay.setVisibility(visible ? View.VISIBLE : View.GONE);
            if (visible) {
                style.liftForControls(overlay, player.isControlsShown());
                if (hasTranslation && !firstTranslation) {
                    Log.i("VerbaCaptions", "Translated cue rendered");
                    firstTranslation = true;
                }
            }
            if (!frame.status.equals(status)) {
                status = frame.status;
                if (!status.isEmpty()) notice(generation, status);
            }
        } else {
            overlay.setVisibility(View.GONE);
        }
        ui.postDelayed(tick, 100);
    }

    private static void setText(TextView view, String value) {
        // Uploaders often hard-wrap lines for a narrow viewport. Let Android reflow each cue
        // once at the viewer's chosen text size, without changing the translation input.
        if (view.getTag() != value) {
            view.setTag(value);
            String line = value.indexOf('\n') < 0 ? value : value.replaceAll("[ \t]*[\r\n]+[ \t]*", " ");
            if (!TextUtils.equals(view.getText(), line)) view.setText(line);
            view.setVisibility(value.isEmpty() ? View.GONE : View.VISIBLE);
        }
    }

    @Override public void close() {
        MediaServiceManager.instance().removeAccountListener(this);
        stop();
        source = null;
        translator.close();
        loader.shutdownNow();
        ui.removeCallbacksAndMessages(null);
    }
}
