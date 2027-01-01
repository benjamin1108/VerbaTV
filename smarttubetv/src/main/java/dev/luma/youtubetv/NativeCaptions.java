package dev.luma.youtubetv;

import android.content.Context;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.text.SpannableStringBuilder;
import android.text.Spanned;
import android.text.TextUtils;
import android.text.style.ForegroundColorSpan;
import android.text.style.RelativeSizeSpan;
import android.util.Log;
import android.view.View;
import android.widget.TextView;

import com.google.android.exoplayer2.upstream.DataSource;
import com.google.android.exoplayer2.upstream.DataSpec;
import com.liskovsoft.mediaserviceinterfaces.data.MediaItemFormatInfo;
import com.liskovsoft.mediaserviceinterfaces.data.MediaSubtitle;
import com.liskovsoft.smartyoutubetv2.common.app.views.PlaybackView;
import com.liskovsoft.smartyoutubetv2.common.exoplayer.ExoMediaSourceFactory;
import com.liskovsoft.smartyoutubetv2.tv.BuildConfig;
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
    private final TextView banner;
    private final TextView debugView;
    private final Runnable debugTick = this::renderDebug;
    private boolean debugEnabled;
    private String inactiveReason = "加载中";
    private final Runnable dismissBanner = () -> hideBanner();
    private boolean errorNotified, simplified;
    private final PlaybackView player;
    private final Runnable onStateChanged;
    private final Context app;
    private final Handler ui = new Handler(Looper.getMainLooper());
    private final View overlay, original;
    private final TextView english, translated;
    private final CaptionTranslator translator;
    private final ExecutorService loader = Executors.newSingleThreadExecutor();
    private final Runnable tick = this::render;
    private final CaptionRhythm.Layout captionLayout = this::layoutPenalty;
    private Future<?> request;
    private String videoId;
    private MediaItemFormatInfo source;
    private String cachedVideoId;
    private EnglishCaptions.Result cachedTrack;
    private String activeSignature;
    private boolean resumed, bilingual, firstTranslation, active;
    private boolean sessionVisible = true;
    private int generation;
    private String status = "";

    public NativeCaptions(View root, PlaybackView player) {
        this(root, player, null);
    }

    public NativeCaptions(View root, PlaybackView player, Runnable onStateChanged) {
        this.player = player;
        this.onStateChanged = onStateChanged;
        app = root.getContext().getApplicationContext();
        translator = new CaptionTranslator(app);
        banner = root.findViewById(R.id.verba_notice);
        debugView = root.findViewById(R.id.verba_caption_debug);
        debugView.addOnLayoutChangeListener((view, l, t, r, b, oldL, oldT, oldR, oldB) -> positionDebug());
        overlay = root.findViewById(R.id.verba_captions);
        original = root.findViewById(R.id.leanback_subtitles);
        english = root.findViewById(R.id.verba_source);
        translated = root.findViewById(R.id.verba_translation);
        MediaServiceManager.instance().addAccountListener(this);
    }

    @Override public void onAccountChanged(Account account) {
        ui.post(() -> {
            CaptionReviewQueue.shared(app).onAccountOrSettingsChanged();
            if (resumed && source != null) {
                deactivate();
                reload(false);
            }
        });
    }

    public void poke() {
        if (!resumed || source == null || !active || !sessionVisible || style == null) return;
        ui.removeCallbacks(tick);
        render();
    }

    public boolean hasAiCaptions() {
        return active;
    }

    public boolean isAiCaptionsEnabled() {
        return active && sessionVisible;
    }

    public boolean debugEnabled() { return debugEnabled; }

    private void positionDebug() {
        if (!debugEnabled) return;
        boolean overlaps = overlay.isShown() && overlay.getLeft() < debugView.getRight()
                && overlay.getY() < debugView.getBottom();
        debugView.setTranslationY(overlaps ? overlay.getY() + overlay.getHeight() - debugView.getTop()
                + 6 * debugView.getResources().getDisplayMetrics().density : 0);
    }

    public void toggleDebug() {
        debugEnabled = !debugEnabled;
        renderDebug();
        notifyStateChanged();
    }

    private void renderDebug() {
        ui.removeCallbacks(debugTick);
        if (!debugEnabled || !resumed || player.isSuggestionsShown()) {
            debugView.setVisibility(View.GONE);
        } else {
            CaptionTranslator.DebugInfo info = active && sessionVisible ? translator.debugInfo()
                    : new CaptionTranslator.DebugInfo("AI 字幕", active ? "已隐藏" : inactiveReason);
            String progress = info.progress();
            String text = info.current + (progress.isEmpty() ? "" : "\n" + progress)
                    + (info.detail.isEmpty() ? "" : "\n" + info.detail);
            if (!TextUtils.equals(text, debugView.getText())) {
                SpannableStringBuilder label = new SpannableStringBuilder(text);
                int flags = Spanned.SPAN_EXCLUSIVE_EXCLUSIVE;
                if (!progress.isEmpty()) {
                    int start = info.current.length() + 1;
                    label.setSpan(new ForegroundColorSpan(0xFFB1EEE5), start, start + progress.length(), flags);
                }
                if (!info.detail.isEmpty()) {
                    int start = text.length() - info.detail.length();
                    label.setSpan(new RelativeSizeSpan(11f / 12), start, text.length(), flags);
                    label.setSpan(new ForegroundColorSpan(info.warning ? 0xFFFFDB8F : 0xFFE5E5E5),
                            start, text.length(), flags);
                }
                debugView.setText(label);
            }
            debugView.setVisibility(View.VISIBLE);
            positionDebug();
        }
        if (debugEnabled && resumed) ui.postDelayed(debugTick, 500);
    }

    public boolean toggleAiCaptions() {
        if (!active) return false;
        sessionVisible = !sessionVisible;
        applyVisibilityState(false);
        return true;
    }

    public void setAiCaptionsEnabled(boolean enabled) {
        if (!active) return;
        if (sessionVisible != enabled || !enabled) {
            sessionVisible = enabled;
            applyVisibilityState(!enabled);
        }
    }

    public void select(String id) {
        if (TextUtils.equals(videoId, id)) return;
        resetVideoState();
        source = null;
        videoId = id;
    }

    public void bind(String id, MediaItemFormatInfo info) {
        if (id == null || (info.getVideoId() != null && !id.equals(info.getVideoId()))) return;
        select(id);
        source = info;
        if (resumed) reload(false);
    }

    public void resume() {
        resumed = true;
        renderDebug();
        if (source != null) reload(false);
    }

    public void stop() {
        resumed = false;
        renderDebug();
        hideBanner();
        translator.pause(active && sessionVisible);
        generation++;
        ui.removeCallbacks(tick);
        if (request != null) request.cancel(true);
        request = null;
        original.setAlpha(1f);
        overlay.setVisibility(View.GONE);
    }

    private void resetVideoState() {
        hideBanner();
        errorNotified = false;
        generation++;
        ui.removeCallbacks(tick);
        if (request != null) request.cancel(true);
        request = null;
        cachedVideoId = null;
        cachedTrack = null;
        sessionVisible = true;
        deactivate();
    }

    private void deactivate() {
        deactivate("加载中");
    }

    private void deactivate(String reason) {
        inactiveReason = reason;
        active = false;
        activeSignature = null;
        translator.clear();
        ui.removeCallbacks(tick);
        original.setAlpha(1f);
        overlay.setVisibility(View.GONE);
        setText(english, "");
        setText(translated, "");
        style = null;
        status = "";
        firstTranslation = false;
        notifyStateChanged();
    }

    private void applyVisibilityState(boolean revealNativeWhenHidden) {
        ui.removeCallbacks(tick);
        if (active && sessionVisible) {
            if (resumed) translator.resume();
            original.setAlpha(0f);
            if (resumed) render();
        } else {
            overlay.setVisibility(View.GONE);
            translator.pause();
            original.setAlpha(!active || revealNativeWhenHidden ? 1f : 0f);
        }
        notifyStateChanged();
    }

    private void notifyStateChanged() {
        if (onStateChanged != null) onStateChanged.run();
    }

    private void reload(boolean forceTrack) {
        final int epoch = ++generation;
        if (request != null) request.cancel(true);
        request = null;
        final MediaItemFormatInfo info = source;
        final String vid = videoId;
        if (info == null || vid == null) return;
        final EnglishCaptions.Result existingTrack =
                (!forceTrack && vid.equals(cachedVideoId)) ? cachedTrack : null;
        request = loader.submit(() -> {
            java.io.File logs = null;
            try {
                if (android.os.Build.VERSION.SDK_INT >= 30) logs = app.getExternalFilesDir("caption-diagnostics");
            } catch (RuntimeException unavailable) { /* Fall back to the app's internal directory. */ }
            try {
                if (logs == null) logs = new java.io.File(app.getNoBackupFilesDir(), "caption-diagnostics");
            } catch (RuntimeException unavailable) { /* Never block playback on diagnostic storage. */ }
            CaptionAudit.use(logs);
            TranslationSettings settings;
            CaptionStyle loadedStyle;
            try {
                settings = TranslationSettings.load(app);
                loadedStyle = CaptionStyle.load(app, settings.accountId);
                settings.requireCurrent();
            } catch (IOException e) {
                notice(epoch, "无法读取 AI 字幕设置，请重新保存");
                ui.post(() -> {
                    if (generation == epoch) deactivate("设置读取失败");
                });
                return;
            }
            if (TranslationSettings.OFF.equals(settings.mode) || !settings.isConfigured()) {
                ui.post(() -> {
                    if (generation == epoch) deactivate(TranslationSettings.OFF.equals(settings.mode) ? "已关闭" : "未配置");
                });
                return;
            }
            try {
                EnglishCaptions.Result raw = existingTrack == null
                        ? EnglishCaptions.loadTracks(asTracks(info.getSubtitles()), this::fetch) : null;
                EnglishCaptions.Result track = existingTrack != null ? existingTrack : CaptionRhythm.prepare(raw);
                long age = System.currentTimeMillis() - BuildConfig.TIMESTAMP;
                boolean trace = !BuildConfig.CAPTION_TRACE_VIDEO.isEmpty() && BuildConfig.CAPTION_TRACE_VIDEO.equals(vid)
                        && age >= 0 && age < 24 * 60 * 60 * 1000L;
                List<CaptionCue> traceSource = trace ? (raw != null ? raw.cues : java.util.Collections.emptyList()) : null;
                if (Thread.currentThread().isInterrupted()) return;
                if (track.cues.isEmpty()) {
                    if (!track.error.isEmpty()) notice(epoch, track.error);
                    ui.post(() -> {
                        if (generation != epoch) return;
                        cachedVideoId = vid;
                        cachedTrack = track;
                        deactivate(track.error.isEmpty() ? "无英文轨" : "字幕不可用");
                    });
                    return;
                }
                final String translatorSig = vid + "\0" + settings.accountId + "\0"
                        + (settings.provider == null ? "" : settings.provider.name()) + "\0"
                        + settings.endpoint + "\0" + settings.model + "\0"
                        + settings.targetLanguage + "\0" + settings.reviewEnabled + "\0" + settings.apiKey + "\0" + settings.revision;
                ui.post(() -> {
                    if (generation != epoch) return;
                    cachedVideoId = vid;
                    cachedTrack = track;
                    style = loadedStyle;
                    simplified = "简体中文".equals(settings.targetLanguage);
                    style.apply(overlay, english, translated, 1f);
                    english.setTag(null);
                    translated.setTag(null);
                    boolean nextBilingual = TranslationSettings.BILINGUAL.equals(settings.mode);
                    boolean modeChanged = bilingual != nextBilingual;
                    bilingual = nextBilingual;
                    if (!translatorSig.equals(activeSignature)) {
                        activeSignature = translatorSig;
                        errorNotified = false;
                        sessionVisible = true;
                        firstTranslation = false;
                        status = "";
                        translator.setTrack(vid, track.cacheKind(), track.cues, settings, player.getDurationMs(), traceSource,
                                info.getTitle(), info.getAuthor());
                        Log.i("VerbaCaptions", "English " + track.kind + ", cues=" + track.cues.size()
                                + ", removedRollups=" + track.removedRollups);
                    } else if (!active || modeChanged) {
                        sessionVisible = true;
                    }
                    active = true;
                    applyVisibilityState(false);
                });
            } catch (JSONException | RuntimeException failure) {
                // Never log the signed URL, the subtitle text, or a provider response.
                notice(epoch, "英文字幕加载失败，已保留播放器原字幕");
                ui.post(() -> {
                    if (generation == epoch) deactivate("加载失败");
                });
            }
        });
    }

    private void notice(int epoch, String message) {
        ui.post(() -> {
            if (generation != epoch || !resumed || banner == null || player.isSuggestionsShown()) return;
            ui.removeCallbacks(dismissBanner);
            banner.animate().cancel();
            banner.setText(message);
            banner.setAlpha(0f);
            banner.setVisibility(View.VISIBLE);
            banner.animate().alpha(1f).setDuration(150).start();
            ui.postDelayed(dismissBanner, 2800);
        });
    }

    private void hideBanner() {
        ui.removeCallbacks(dismissBanner);
        if (banner != null) {
            banner.animate().cancel();
            banner.setVisibility(View.GONE);
        }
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
        if (!resumed || source == null || !active || !sessionVisible || style == null) return;
        long now = player.getPositionMs();
        boolean playing = player.isPlaying();
        float speed = player.getSpeed();
        long delay = 100L;
        if (now >= 0) {
            CaptionTranslator.Frame frame = translator.displayAt(now, speed, captionLayout,
                    player.getPlayWhenReady() && !playing);
            delay = translator.nextWakeMs(now, speed, playing);
            boolean hasTranslation = !frame.translation.isEmpty();
            setText(english, bilingual || !hasTranslation ? frame.source : "");
            // Only a structurally multi-voice source may request extra rows.
            setText(translated, frame.source.indexOf('\n') >= 0 || frame.translation.indexOf('\n') < 0
                    ? frame.translation : CaptionText.speech(frame.translation));
            boolean visible = !frame.source.isEmpty() && !player.isSuggestionsShown();
            overlay.setVisibility(visible ? View.VISIBLE : View.GONE);
            if (visible) {
                style.liftForControls(overlay, player.isControlsShown());
                positionDebug();
                if (hasTranslation && !firstTranslation) {
                    Log.i("VerbaCaptions", "Translated cue rendered");
                    firstTranslation = true;
                }
            }
            if (!frame.status.equals(status)) {
                status = frame.status;
                // Temporary timeouts, formatting errors and retries stay out of the viewing area.
                String warning = translator.persistentNotice();
                if (!errorNotified && !warning.isEmpty()) {
                    errorNotified = true;
                    notice(generation, warning);
                }
            }
        } else {
            overlay.setVisibility(View.GONE);
        }
        ui.postDelayed(tick, delay);
    }

    private double layoutPenalty(String source, String text) {
        if (!(overlay.getParent() instanceof View)) return 0;
        View parent = (View) overlay.getParent();
        android.view.ViewGroup.MarginLayoutParams lp = (android.view.ViewGroup.MarginLayoutParams) overlay.getLayoutParams();
        int width = parent.getWidth() - lp.leftMargin - lp.rightMargin - overlay.getPaddingLeft() - overlay.getPaddingRight();
        if (width <= 0) return 0;
        int zh = (int) Math.ceil(translated.getPaint().measureText(text) / width);
        int en = bilingual ? (int) Math.ceil(english.getPaint().measureText(source) / width) : 0;
        int height = zh * translated.getLineHeight() + en * english.getLineHeight()
                + overlay.getPaddingTop() + overlay.getPaddingBottom() + (bilingual ? english.getPaddingTop() : 0);
        return (zh > 2 || en > 2 || height > parent.getHeight() * .26 ? CaptionRhythm.OVERFLOW_PENALTY : 0)
                + (zh > 1 ? 16 : 0) + (en > 1 ? 10 : 0);
    }

    private void setText(TextView view, String value) {
        if (value.equals(view.getTag())) return;
        view.setTag(value);
        String line = CaptionText.display(value);
        if (view == translated && simplified) line = ChineseDisplay.simplify(line);
        if (!TextUtils.equals(view.getText(), line)) view.setText(line);
        view.setVisibility(line.isEmpty() ? View.GONE : View.VISIBLE);
        overlay.invalidate();
    }

    @Override public void close() {
        MediaServiceManager.instance().removeAccountListener(this);
        stop();
        cachedVideoId = null;
        cachedTrack = null;
        activeSignature = null;
        active = false;
        source = null;
        translator.close();
        loader.shutdownNow();
        ui.removeCallbacksAndMessages(null);
    }
}
