package dev.luma.youtubetv;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowManager;
import android.widget.Button;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.SeekBar;
import android.widget.TextView;

import androidx.annotation.OptIn;
import androidx.media3.common.AudioAttributes;
import androidx.media3.common.C;
import androidx.media3.common.PlaybackException;
import androidx.media3.common.Player;
import androidx.media3.common.util.UnstableApi;
import androidx.media3.datasource.DefaultHttpDataSource;
import androidx.media3.exoplayer.ExoPlayer;
import androidx.media3.exoplayer.source.DefaultMediaSourceFactory;
import androidx.media3.exoplayer.source.MediaSource;
import androidx.media3.exoplayer.source.MergingMediaSource;
import androidx.media3.ui.PlayerView;

import java.io.IOException;
import java.util.Collections;
import java.util.Locale;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

@OptIn(markerClass = UnstableApi.class)
public final class PlayerActivity extends Activity {
    private static final int WHITE = 0xfff1f1f1;
    private static final int MUTED = 0xffc8c8c8;
    private static final int RED = 0xffff0033;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService loader = Executors.newSingleThreadExecutor();
    private final ExecutorService captionLoader = Executors.newSingleThreadExecutor();
    private String videoId, title;
    private boolean started, resumed, autoPlay = true, subtitlesHidden, scrubbing;
    private boolean settingsReadFailed;
    private int loadNumber, consumedKey = KeyEvent.KEYCODE_UNKNOWN;
    private long positionMs;
    private Future<?> pending;
    private Future<?> captionTask;
    private int captionVersion;
    private EnglishCaptions.Result captionTrack;
    private ExoPlayer player;
    private YouTubeGateway.Playback media;
    private TranslationSettings settings;
    private CaptionTranslator translator;

    private FrameLayout root;
    private PlayerView picture;
    private LinearLayout controls, captionBox, notice;
    private TextView primaryCaption, secondaryCaption, time, captionStatus, noticeText;
    private Button play, retry;
    private ProgressBar spinner;
    private SeekBar progress;
    private final Runnable hide = () -> {
        if (player != null && player.isPlaying() && !scrubbing) setControls(false);
    };
    private final Runnable tick = new Runnable() {
        @Override public void run() {
            if (!resumed) return;
            updateClock();
            main.postDelayed(this, 180);
        }
    };

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        getWindow().getDecorView().setSystemUiVisibility(View.SYSTEM_UI_FLAG_FULLSCREEN
                | View.SYSTEM_UI_FLAG_HIDE_NAVIGATION | View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY);
        videoId = getIntent().getStringExtra("videoId");
        title = getIntent().getStringExtra("title");
        if (state != null) {
            positionMs = state.getLong("position");
            autoPlay = state.getBoolean("play", true);
            subtitlesHidden = state.getBoolean("subtitlesHidden");
        }
        translator = new CaptionTranslator(getApplicationContext());
        buildScreen();
    }

    private void buildScreen() {
        root = new FrameLayout(this);
        root.setBackgroundColor(Color.BLACK);
        root.setFocusableInTouchMode(true);
        picture = new PlayerView(this);
        picture.setUseController(false);
        picture.setFocusable(false);
        picture.setShowBuffering(PlayerView.SHOW_BUFFERING_WHEN_PLAYING);
        root.addView(picture, new FrameLayout.LayoutParams(-1, -1));

        controls = column();
        controls.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                new int[]{0x00000000, 0xcf000000, 0xf5000000}));
        controls.setPadding(dp(36), dp(32), dp(36), dp(18));
        root.addView(controls, new FrameLayout.LayoutParams(-1, -2, Gravity.BOTTOM));
        TextView film = label(TextUtils.isEmpty(title) ? "YouTube" : title, 22, WHITE);
        film.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        film.setSingleLine();
        film.setEllipsize(TextUtils.TruncateAt.END);
        controls.addView(film);
        LinearLayout timeline = row();
        controls.addView(timeline);
        progress = new SeekBar(this);
        progress.setMax(1000);
        progress.setContentDescription("播放进度");
        progress.setProgressTintList(android.content.res.ColorStateList.valueOf(RED));
        progress.setThumbTintList(android.content.res.ColorStateList.valueOf(RED));
        progress.setPadding(dp(4), 0, dp(8), 0);
        timeline.addView(progress, new LinearLayout.LayoutParams(0, dp(36), 1));
        time = label("", 14, MUTED);
        time.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        timeline.addView(time);
        progress.setOnSeekBarChangeListener(new SeekBar.OnSeekBarChangeListener() {
            @Override public void onStartTrackingTouch(SeekBar bar) { scrubbing = true; }
            @Override public void onStopTrackingTouch(SeekBar bar) {
                scrubbing = false;
                if (canSeek()) player.seekTo(player.getDuration() * bar.getProgress() / 1000);
                scheduleHide();
            }
            @Override public void onProgressChanged(SeekBar bar, int value, boolean user) {
                if (user && canSeek()) {
                    long at = player.getDuration() * value / 1000;
                    if (!scrubbing) player.seekTo(at);
                    setTime(at, player.getDuration());
                }
            }
        });
        progress.setOnKeyListener((view, key, event) -> {
            if (key != KeyEvent.KEYCODE_DPAD_LEFT && key != KeyEvent.KEYCODE_DPAD_RIGHT) return false;
            if (event.getAction() == KeyEvent.ACTION_DOWN) skip(key == KeyEvent.KEYCODE_DPAD_LEFT ? -10000 : 10000);
            return true;
        });
        LinearLayout actions = row();
        controls.addView(actions);
        play = action(actions, "播放", this::togglePlayback);
        action(actions, "CC  字幕", this::captionMenu);
        captionStatus = label("", 14, MUTED);
        captionStatus.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
        captionStatus.setMaxLines(2);
        actions.addView(captionStatus, new LinearLayout.LayoutParams(0, -2, 1));
        controls.addOnLayoutChangeListener((v, l, t, r, b, oldL, oldT, oldR, oldB) -> {
            if (b - t != oldB - oldT) positionCaptions();
        });

        captionBox = column();
        captionBox.setGravity(Gravity.CENTER);
        captionBox.setBackground(round(0xd9000000, 5));
        captionBox.setPadding(dp(12), dp(4), dp(12), dp(4));
        primaryCaption = captionLine(23, Color.WHITE);
        secondaryCaption = captionLine(17, 0xffe2e2e2);
        captionBox.addView(primaryCaption);
        captionBox.addView(secondaryCaption);
        captionBox.setVisibility(View.GONE);
        root.addView(captionBox, new FrameLayout.LayoutParams(-2, -2, Gravity.BOTTOM | Gravity.CENTER_HORIZONTAL));

        notice = column();
        notice.setPadding(dp(26), dp(18), dp(26), dp(18));
        notice.setGravity(Gravity.CENTER);
        notice.setBackground(round(0xe91c1c1c, 16));
        spinner = new ProgressBar(this);
        spinner.setIndeterminateTintList(android.content.res.ColorStateList.valueOf(WHITE));
        notice.addView(spinner, new LinearLayout.LayoutParams(dp(32), dp(32)));
        noticeText = label("", 17, WHITE);
        noticeText.setMaxWidth(dp(520));
        noticeText.setGravity(Gravity.CENTER);
        noticeText.setPadding(0, dp(8), 0, dp(8));
        notice.addView(noticeText);
        retry = action(notice, "重试播放", () -> { media = null; loadMedia(); });
        root.addView(notice, new FrameLayout.LayoutParams(-2, -2, Gravity.CENTER));
        setContentView(root);
        root.setOnClickListener(v -> { if (notice.getVisibility() != View.VISIBLE) setControls(!controlsVisible()); });
    }

    @Override protected void onStart() {
        super.onStart();
        started = true;
        try {
            settings = TranslationSettings.load(this);
            settingsReadFailed = false;
        } catch (IOException e) {
            settings = TranslationSettings.defaults();
            settingsReadFailed = true;
        }
        if (media == null) loadMedia();
        else prepare(media);
    }

    private void loadMedia() {
        if (pending != null) pending.cancel(true);
        cancelCaptionLoad();
        captionTrack = null;
        int version = ++loadNumber;
        releasePlayer();
        translator.clear();
        if (videoId == null || !videoId.matches("[A-Za-z0-9_-]{11}")) {
            showNotice("视频 ID 无效，请返回重新选择。", false, false);
            return;
        }
        showNotice("正在打开视频…", true, false);
        pending = loader.submit(() -> {
            try {
                YouTubeGateway.Playback result = YouTubeGateway.get(getApplicationContext()).playback(videoId);
                main.post(() -> { if (started && version == loadNumber) prepare(result); });
            } catch (Exception e) {
                main.post(() -> {
                    if (started && version == loadNumber) {
                        String message = e.getMessage();
                        if (TextUtils.isEmpty(message) || message.length() > 170 || message.contains("://")) {
                            message = "无法获取此视频，请检查连接后重试。";
                        }
                        showNotice(message, false, true);
                    }
                });
            }
        });
    }

    private void prepare(YouTubeGateway.Playback result) {
        media = result;
        notice.setVisibility(View.GONE);
        player = new ExoPlayer.Builder(this).build();
        player.setAudioAttributes(AudioAttributes.DEFAULT, true);
        player.setTrackSelectionParameters(player.getTrackSelectionParameters().buildUpon()
                .setTrackTypeDisabled(C.TRACK_TYPE_TEXT, true).build());
        picture.setPlayer(player);
        player.addListener(new Player.Listener() {
            @Override public void onIsPlayingChanged(boolean playing) {
                if (player == null) return;
                root.setKeepScreenOn(playing);
                if (playing) scheduleHide();
            }
            @Override public void onPlaybackStateChanged(int state) {
                if (state == Player.STATE_ENDED) setControls(true);
                updateClock();
            }
            @Override public void onPlayerError(PlaybackException e) {
                showNotice("播放中断，请重新载入视频。", false, true);
            }
        });
        DefaultHttpDataSource.Factory http = new DefaultHttpDataSource.Factory()
                .setUserAgent(YouTubeGateway.USER_AGENT);
        DefaultMediaSourceFactory sources = new DefaultMediaSourceFactory(http);
        MediaSource pictureSource = sources.createMediaSource(result.mediaItem);
        MediaSource stream = result.audioItem == null ? pictureSource :
                new MergingMediaSource(pictureSource, sources.createMediaSource(result.audioItem));
        player.setMediaSource(stream, positionMs);
        player.setPlayWhenReady(resumed && autoPlay);
        player.prepare();
        setControls(true);
        bindCaptions();
    }

    private void bindCaptions() {
        translator.clear();
        showCaption("", "");
        if (subtitlesHidden || media == null) {
            cancelCaptionLoad();
            return;
        }
        if (captionTrack != null) translator.setTrack(videoId, captionTrack.kind, captionTrack.cues, settings);
        else if (captionTask == null) loadCaptions(false);
    }

    private void cancelCaptionLoad() {
        captionVersion++;
        if (captionTask != null) captionTask.cancel(true);
        captionTask = null;
    }

    private void loadCaptions(boolean refresh) {
        cancelCaptionLoad();
        int version = captionVersion;
        YouTubeGateway.Playback current = media;
        String id = videoId;
        captionTask = captionLoader.submit(() -> {
            EnglishCaptions.Result result;
            try {
                result = refresh ? YouTubeGateway.get(getApplicationContext()).refreshCaptions(id)
                        : current.loadCaptions();
            } catch (Exception failure) {
                result = new EnglishCaptions.Result(Collections.emptyList(), "", "英文字幕暂时无法读取，请重试");
            }
            EnglishCaptions.Result fetched = result;
            main.post(() -> {
                if (!started || version != captionVersion || media != current) return;
                captionTask = null;
                // An explicit retry of a fallback track can fail. Keep its working English cues in that case.
                if (captionTrack == null || captionTrack.cues.isEmpty() || !fetched.cues.isEmpty()) captionTrack = fetched;
                bindCaptions();
                updateClock();
            });
        });
    }

    private String trackStatus() {
        if (captionTrack == null) return "正在读取英文字幕…";
        if (!captionTrack.error.isEmpty()) return captionTrack.error;
        if (captionTrack.cues.isEmpty()) return "此视频没有可用的英文字幕";
        return "asr".equals(captionTrack.kind) ? "自动英文字幕" : "人工英文字幕";
    }

    private void updateClock() {
        if (player == null || media == null || notice.getVisibility() == View.VISIBLE) return;
        long now = player.getCurrentPosition();
        long duration = player.getDuration();
        if (!scrubbing) {
            progress.setEnabled(canSeek());
            progress.setProgress(duration > 0 ? (int) (1000 * (double) now / duration) : 0);
            setTime(now, duration);
        }
        setText(play, player.getPlaybackState() == Player.STATE_ENDED ? "重播" :
                player.getPlayWhenReady() ? "暂停" : "播放");
        if (!resumed || subtitlesHidden || captionTrack == null || captionTrack.cues.isEmpty()) {
            showCaption("", "");
            setText(captionStatus, subtitlesHidden ? "字幕已关闭" : trackStatus());
            return;
        }
        CaptionTranslator.Frame frame = translator.update(now);
        boolean translated = !TranslationSettings.OFF.equals(settings.mode) && !frame.translation.isEmpty();
        String primary = translated ? frame.translation : frame.source;
        String secondary = translated && TranslationSettings.BILINGUAL.equals(settings.mode) ? frame.source : "";
        showCaption(primary, secondary);
        String source = trackStatus();
        String status = settingsReadFailed ? "设置读取失败，请重新保存" : frame.status;
        if (status.isEmpty() && !TranslationSettings.OFF.equals(settings.mode) && frame.totalCount > 0) {
            status = frame.translatedCount == frame.totalCount ? "翻译已完成" :
                    "已翻译 " + frame.translatedCount + " / " + frame.totalCount;
        }
        setText(captionStatus, status.isEmpty() ? source : source + "  ·  " + status);
    }

    private void showCaption(String first, String second) {
        if (captionBox == null) return;
        setText(primaryCaption, first);
        setText(secondaryCaption, second);
        secondaryCaption.setVisibility(second.isEmpty() ? View.GONE : View.VISIBLE);
        captionBox.setVisibility(first.isEmpty() ? View.GONE : View.VISIBLE);
    }

    private void captionMenu() {
        if (media == null) return;
        main.removeCallbacks(hide);
        String track = trackStatus();
        String[] labels = {"双语字幕", "仅显示译文", "仅显示英文", "关闭字幕", "重试字幕翻译", "翻译服务设置"};
        int current = subtitlesHidden ? 3 : TranslationSettings.OFF.equals(settings.mode) ? 2 :
                TranslationSettings.TRANSLATION.equals(settings.mode) ? 1 : 0;
        AlertDialog dialog = new AlertDialog.Builder(this).setTitle("字幕 · " + track)
                .setSingleChoiceItems(labels, current, (d, which) -> {
                    d.dismiss();
                    if (which == 5) {
                        startActivity(new Intent(this, SettingsActivity.class));
                    } else if (which == 4) {
                        subtitlesHidden = false;
                        if (captionTrack == null || captionTrack.cues.isEmpty() || !captionTrack.error.isEmpty()) {
                            if (captionTrack != null && captionTrack.cues.isEmpty()) captionTrack = null;
                            loadCaptions(true);
                        } else bindCaptions();
                    } else {
                        subtitlesHidden = which == 3;
                        if (!subtitlesHidden) {
                            String mode = which == 0 ? TranslationSettings.BILINGUAL :
                                    which == 1 ? TranslationSettings.TRANSLATION : TranslationSettings.OFF;
                            settings = new TranslationSettings(settings.endpoint, settings.apiKey, settings.model,
                                    settings.targetLanguage, mode);
                            try {
                                if (!settingsReadFailed) settings.save(this);
                            } catch (IOException e) {
                                settingsReadFailed = true;
                            }
                        }
                        bindCaptions();
                        if (which <= 1 && !settings.isConfigured()) {
                            startActivity(new Intent(this, SettingsActivity.class));
                        }
                    }
                    updateClock();
                }).create();
        dialog.setOnDismissListener(d -> scheduleHide());
        dialog.show();
    }

    private void showNotice(String message, boolean loading, boolean canRetry) {
        setControls(false);
        showCaption("", "");
        noticeText.setText(message);
        spinner.setVisibility(loading ? View.VISIBLE : View.GONE);
        retry.setVisibility(canRetry ? View.VISIBLE : View.GONE);
        notice.setVisibility(View.VISIBLE);
        if (canRetry) retry.requestFocus();
    }

    private boolean canSeek() {
        return player != null && player.isCurrentMediaItemSeekable() && player.getDuration() > 0;
    }

    private void skip(long amount) {
        if (!canSeek()) return;
        player.seekTo(Math.max(0, Math.min(player.getDuration(), player.getCurrentPosition() + amount)));
        updateClock();
        scheduleHide();
    }

    private void togglePlayback() {
        if (player == null) return;
        if (player.getPlaybackState() == Player.STATE_ENDED) {
            player.seekToDefaultPosition();
            player.play();
        } else if (player.getPlayWhenReady()) player.pause();
        else player.play();
        updateClock();
    }

    private boolean controlsVisible() {
        return controls.getVisibility() == View.VISIBLE;
    }

    private void setControls(boolean visible) {
        controls.setVisibility(visible ? View.VISIBLE : View.GONE);
        if (visible) {
            if (!controls.hasFocus()) play.requestFocus();
            scheduleHide();
        } else {
            main.removeCallbacks(hide);
            root.requestFocus();
        }
        positionCaptions();
    }

    private void positionCaptions() {
        if (captionBox == null) return;
        FrameLayout.LayoutParams params = (FrameLayout.LayoutParams) captionBox.getLayoutParams();
        int inset = controlsVisible() ? Math.max(dp(112), controls.getHeight() - dp(14)) : dp(24);
        if (params.bottomMargin != inset) {
            params.bottomMargin = inset;
            params.leftMargin = dp(28);
            params.rightMargin = dp(28);
            captionBox.setLayoutParams(params);
        }
    }

    private void scheduleHide() {
        main.removeCallbacks(hide);
        if (controlsVisible() && player != null && player.isPlaying()) main.postDelayed(hide, 5200);
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        int key = event.getKeyCode();
        if (event.getAction() == KeyEvent.ACTION_UP && key == consumedKey) {
            consumedKey = KeyEvent.KEYCODE_UNKNOWN;
            return true;
        }
        if (event.getAction() != KeyEvent.ACTION_DOWN || player == null || notice.getVisibility() == View.VISIBLE) {
            return super.dispatchKeyEvent(event);
        }
        if (key == KeyEvent.KEYCODE_CAPTIONS || key == KeyEvent.KEYCODE_MENU) {
            if (event.getRepeatCount() == 0) captionMenu();
        } else if (key == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE) {
            if (event.getRepeatCount() == 0) togglePlayback();
        } else if (key == KeyEvent.KEYCODE_MEDIA_PLAY) {
            player.play();
        } else if (key == KeyEvent.KEYCODE_MEDIA_PAUSE) {
            player.pause();
        } else if (!controlsVisible() && (key == KeyEvent.KEYCODE_DPAD_CENTER || key == KeyEvent.KEYCODE_ENTER ||
                key == KeyEvent.KEYCODE_DPAD_UP || key == KeyEvent.KEYCODE_DPAD_DOWN ||
                key == KeyEvent.KEYCODE_DPAD_LEFT || key == KeyEvent.KEYCODE_DPAD_RIGHT)) {
            setControls(true);
            if (key == KeyEvent.KEYCODE_DPAD_LEFT || key == KeyEvent.KEYCODE_DPAD_RIGHT) {
                progress.requestFocus();
                skip(key == KeyEvent.KEYCODE_DPAD_LEFT ? -10000 : 10000);
            }
        } else {
            if (controlsVisible()) scheduleHide();
            return super.dispatchKeyEvent(event);
        }
        consumedKey = key;
        return true;
    }

    @Override public void onBackPressed() {
        if (controlsVisible() && notice.getVisibility() != View.VISIBLE) setControls(false);
        else super.onBackPressed();
    }

    @Override protected void onResume() {
        super.onResume();
        resumed = true;
        if (player != null) player.setPlayWhenReady(autoPlay);
        main.post(tick);
    }

    @Override protected void onPause() {
        resumed = false;
        main.removeCallbacks(tick);
        main.removeCallbacks(hide);
        if (player != null) {
            autoPlay = player.getPlayWhenReady();
            player.pause();
        }
        super.onPause();
    }

    @Override protected void onStop() {
        started = false;
        ++loadNumber;
        if (pending != null) pending.cancel(true);
        cancelCaptionLoad();
        releasePlayer();
        translator.clear();
        super.onStop();
    }

    private void releasePlayer() {
        if (player == null) return;
        positionMs = player.getCurrentPosition();
        picture.setPlayer(null);
        player.release();
        player = null;
        root.setKeepScreenOn(false);
    }

    @Override protected void onSaveInstanceState(Bundle state) {
        super.onSaveInstanceState(state);
        state.putLong("position", player == null ? positionMs : player.getCurrentPosition());
        state.putBoolean("play", resumed && player != null ? player.getPlayWhenReady() : autoPlay);
        state.putBoolean("subtitlesHidden", subtitlesHidden);
    }

    @Override protected void onDestroy() {
        main.removeCallbacksAndMessages(null);
        loader.shutdownNow();
        captionLoader.shutdownNow();
        translator.close();
        super.onDestroy();
    }

    private TextView captionLine(int size, int color) {
        TextView view = label("", size, color);
        view.setGravity(Gravity.CENTER);
        view.setIncludeFontPadding(false);
        view.setShadowLayer(dp(2), 0, dp(1), Color.BLACK);
        return view;
    }

    private void setTime(long now, long duration) {
        setText(time, clock(now) + " / " + (duration > 0 ? clock(duration) : "–:––"));
    }

    private static String clock(long ms) {
        long sec = Math.max(0, ms / 1000);
        return sec >= 3600 ? String.format(Locale.ROOT, "%d:%02d:%02d", sec / 3600, sec / 60 % 60, sec % 60)
                : String.format(Locale.ROOT, "%d:%02d", sec / 60, sec % 60);
    }

    private static void setText(TextView view, String value) {
        if (!TextUtils.equals(view.getText(), value)) view.setText(value);
    }

    private LinearLayout row() {
        LinearLayout layout = new LinearLayout(this);
        layout.setGravity(Gravity.CENTER_VERTICAL);
        return layout;
    }

    private LinearLayout column() {
        LinearLayout layout = new LinearLayout(this);
        layout.setOrientation(LinearLayout.VERTICAL);
        return layout;
    }

    private Button action(LinearLayout parent, String text, Runnable run) {
        Button button = new Button(this);
        button.setAllCaps(false);
        button.setText(text);
        button.setTextSize(15);
        button.setTextColor(WHITE);
        button.setBackground(round(0xff383838, 24));
        button.setPadding(dp(18), 0, dp(18), 0);
        button.setOnFocusChangeListener((v, focus) -> {
            button.setBackground(round(focus ? WHITE : 0xff383838, 24));
            button.setTextColor(focus ? Color.BLACK : WHITE);
        });
        button.setOnClickListener(v -> run.run());
        LinearLayout.LayoutParams lp = new LinearLayout.LayoutParams(-2, dp(42));
        lp.rightMargin = dp(8);
        parent.addView(button, lp);
        return button;
    }

    private TextView label(String text, int size, int color) {
        return HomeStyle.text(this, text, size, color, false);
    }

    private GradientDrawable round(int color, int radius) {
        return HomeStyle.shape(this, color, radius);
    }

    private int dp(int value) {
        return HomeStyle.dp(this, value);
    }
}
