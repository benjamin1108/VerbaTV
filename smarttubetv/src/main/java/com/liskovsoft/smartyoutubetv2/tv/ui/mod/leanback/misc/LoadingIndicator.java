package com.liskovsoft.smartyoutubetv2.tv.ui.mod.leanback.misc;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.graphics.drawable.Drawable;
import android.os.SystemClock;
import android.view.View;
import androidx.core.content.ContextCompat;
import androidx.core.content.res.ResourcesCompat;
import com.google.android.exoplayer2.Player;
import com.liskovsoft.smartyoutubetv2.common.exoplayer.other.ExoPlayerInitializer;
import com.liskovsoft.smartyoutubetv2.tv.R;

/** Transient TV status, outside the central viewing and subtitle area. */
public final class LoadingIndicator extends View {
    private final float scale;
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG | Paint.SUBPIXEL_TEXT_FLAG);
    private final Drawable icon;
    private final LinearGradient background;
    private final boolean playback;
    private final Typeface label = Typeface.create("sans-serif-medium", Typeface.NORMAL);
    private final Typeface figures;
    private long shownAt;
    private Player player;
    private OpeningScene opening;
    private boolean sourceReady, rendered;

    LoadingIndicator(Context context, boolean playback) {
        super(context);
        this.playback = playback;
        scale = getResources().getDisplayMetrics().density;
        icon = ContextCompat.getDrawable(context, R.drawable.verba_icon);
        if (icon != null) icon.setBounds(0, 0, 20, 20);
        Typeface font;
        try { font = ResourcesCompat.getFont(context, R.font.jakarta_medium); }
        catch (RuntimeException ignored) { font = label; }
        figures = font;
        background = new LinearGradient(0, 0, 145, 39, 0xe51a3039, 0xe00c141e, Shader.TileMode.CLAMP);
        setFocusable(false);
        setClickable(false);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
    }

    public void bind(Player player) { this.player = player; }
    void attach(OpeningScene view) { opening = view; }

    public void connecting(com.liskovsoft.smartyoutubetv2.common.app.models.data.Video video) {
        rendered = sourceReady = false;
        if (opening != null) opening.select(video);
        layoutIndicator();
    }
    public void preparing() { sourceReady = true; }
    public void firstFrame() { rendered = true; layoutIndicator(); }

    private void layoutIndicator() {
        if (opening == null) return;
        boolean initial = !rendered && getVisibility() == VISIBLE && isShown() && getParent() instanceof View;
        if (initial && opening.getVisibility() != VISIBLE) {
            opening.setVisibility(VISIBLE);
            opening.setAlpha(0f);
            opening.animate().alpha(1f).setDuration(220).start();
        } else if (!initial) {
            opening.animate().cancel();
            opening.setVisibility(GONE);
        }
        setTranslationX(initial ? ((View) getParent()).getWidth() * 62f / 960 - 33 * scale : 0f);
        setTranslationY(initial ? ((View) getParent()).getHeight() * 325f / 540 - 26 * scale : 0f);
    }

    @Override protected void onVisibilityChanged(View view, int visibility) {
        super.onVisibilityChanged(view, visibility);
        if (visibility == VISIBLE) shownAt = SystemClock.uptimeMillis();
        layoutIndicator();
    }

    @Override protected void onDraw(Canvas canvas) {
        if (!isShown() || getWindowVisibility() != VISIBLE) return;
        long now = SystemClock.uptimeMillis();
        float opacity = Math.min(1f, (now - shownAt) / 190f);
        float fade = 1f - (1f - opacity) * (1f - opacity) * (1f - opacity);
        int checkpoint = canvas.save();
        canvas.scale(scale, scale);
        canvas.translate(0, (1f - fade) * 3f);
        double phase = now % 1450 / 1450d * 2 * Math.PI;
        if (!playback) {
            dots(canvas, 10, 12, phase, fade);
        } else {
            boolean buffering = sourceReady && player != null && player.getPlaybackState() == Player.STATE_BUFFERING;
            boolean ready = sourceReady && player != null && player.getPlaybackState() == Player.STATE_READY;
            long millis = buffering ? Math.max(0L, player.getTotalBufferedDuration()) : 0L;
            String name = !sourceReady ? "正在连接" : ready ? "准备播放" : "正在缓冲";
            String metric = null;
            if (millis > 0 && buffering) {
                if (player.isCurrentWindowDynamic()) {
                    // Live startup has an adaptive threshold. Only report the measured duration.
                    metric = millis / 1000 + "." + (millis % 1000) / 100 + "s";
                } else {
                    int goal = rendered ? ExoPlayerInitializer.REBUFFER_MS : ExoPlayerInitializer.START_MS;
                    float speed = Math.max(.1f, player.getPlaybackParameters().speed);
                    int percent = Math.min(100, (int) (100d * millis / (goal * speed)));
                    metric = percent + "%";
                    if (percent == 100) { name = "准备播放"; metric = null; }
                }
            }
            paint.setStyle(Paint.Style.FILL);
            paint.setShader(background);
            paint.setAlpha(Math.round(255 * fade));
            canvas.drawRoundRect(1, 1, 148, 39, 19, 19, paint);
            paint.setShader(null);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(.7f);
            paint.setColor(0x40c6fff6);
            paint.setAlpha(Math.round(64 * fade));
            canvas.drawRoundRect(1, 1, 148, 39, 19, 19, paint);
            paint.setStyle(Paint.Style.FILL);
            if (icon != null) {
                canvas.save();
                canvas.translate(12, 10);
                icon.setAlpha(Math.round(255 * fade));
                icon.draw(canvas);
                canvas.restore();
            }
            paint.setTextSize(14f);
            paint.setTypeface(label);
            paint.setTextAlign(Paint.Align.LEFT);
            paint.setColor(0xffeff8fa);
            paint.setAlpha(Math.round(255 * fade));
            canvas.drawText(name, 40, 20 - (paint.ascent() + paint.descent()) * .5f, paint);
            if (metric == null) {
                dots(canvas, 113, 20, phase, fade);
            } else {
                paint.setTypeface(figures);
                paint.setTextAlign(Paint.Align.RIGHT);
                paint.setColor(0xff82f0db);
                paint.setAlpha(Math.round(255 * fade));
                paint.setTextSize(13);
                canvas.drawText(metric, 135, 20 - (paint.ascent() + paint.descent()) * .5f, paint);
            }
        }
        canvas.restoreToCount(checkpoint);
        postInvalidateDelayed(33);
    }

    private void dots(Canvas c, float x, float y, double phase, float opacity) {
        paint.setColor(0xff7df1d9);
        for (int i = 0; i < 3; i++) {
            float level = (float) Math.pow(.5 + .5 * Math.cos(phase - i * 1.05), 3);
            paint.setAlpha(Math.round((76 + 179 * level) * opacity));
            c.drawCircle(x + i * (playback ? 8 : 11), y - 1.5f * level, (playback ? 1.8f : 2.4f) + .65f * level, paint);
        }
    }
}
