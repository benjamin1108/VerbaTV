package dev.luma.youtubetv;

import android.content.Context;
import com.liskovsoft.smartyoutubetv2.tv.R;
import android.content.SharedPreferences;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.IOException;

/** A single styling path for the live TV preview and the native player's caption layer. */
public final class CaptionStyle {
    static final String[] COLOR_NAMES = {"琥珀橙", "雪白", "明黄", "薄荷青", "天蓝", "珊瑚红", "浅紫", "青柠"};
    static final int[] COLORS = {0xFFFFB21C, 0xFFFFFFFF, 0xFFFFE562, 0xFF5DE8D0,
            0xFF89CEFF, 0xFFFF947A, 0xFFD4B2FF, 0xFFCCF88A};
    static final String[] PLACEMENTS = {"底部", "底部偏上", "下三分之一", "居中", "顶部"};
    static final String[] SIZES = {"小", "较小", "标准", "较大", "大"};
    private static final int[] TARGET_SP = {21, 24, 27, 31, 36};
    private static final int[] SOURCE_SP = {13, 15, 17, 20, 23};
    private static final int[] MARGIN_DP = {34, 61, 104, 0, 40};
    private static volatile Typeface chinese, latin;

    private static synchronized void loadFonts(Context context) {
        if (latin != null && chinese != null) return;
        try {
            latin = androidx.core.content.res.ResourcesCompat.getFont(context, R.font.jakarta_medium);
            chinese = androidx.core.content.res.ResourcesCompat.getFont(context, R.font.noto_sc_semibold);
        } catch (RuntimeException unsupported) {
            latin = Typeface.DEFAULT;
            chinese = Typeface.create("sans-serif-medium", Typeface.NORMAL);
        }
    }

    int targetColor;
    int sourceColor = 1;
    int targetSize = 2;
    int sourceSize = 2;
    int placement;
    int transparency = 60;

    public static CaptionStyle load(Context context) throws IOException {
        return load(context, TranslationSettings.accountId(context));
    }

    private static SharedPreferences prefs(Context context, String accountId) {
        return context.getSharedPreferences("verba.captions.style.v1." + accountId, Context.MODE_PRIVATE);
    }

    static CaptionStyle load(Context context, String accountId) {
        loadFonts(context.getApplicationContext());
        SharedPreferences p = prefs(context, accountId);
        CaptionStyle s = new CaptionStyle();
        s.targetColor = range(p, "target.color", s.targetColor, COLORS.length);
        s.sourceColor = range(p, "source.color", s.sourceColor, COLORS.length);
        s.targetSize = range(p, "target.size", s.targetSize, SIZES.length);
        s.sourceSize = range(p, "source.size", s.sourceSize, SIZES.length);
        s.placement = range(p, "position", s.placement, PLACEMENTS.length);
        s.transparency = range(p, "transparency", s.transparency, 101);
        return s;
    }

    private static int range(SharedPreferences p, String name, int fallback, int count) {
        int value = p.getInt(name, fallback);
        return value >= 0 && value < count ? value : fallback;
    }

    void save(Context context, String accountId) {
        prefs(context, accountId).edit()
                .putInt("target.color", targetColor).putInt("source.color", sourceColor)
                .putInt("target.size", targetSize).putInt("source.size", sourceSize)
                .putInt("position", placement).putInt("transparency", transparency).apply();
    }

    public void apply(View overlay, TextView english, TextView translated, float scale) {
        float unit = overlay.getResources().getDisplayMetrics().density * scale;
        if (overlay instanceof LinearLayout && ((LinearLayout) overlay).indexOfChild(translated) == 1) {
            LinearLayout stack = (LinearLayout) overlay;
            stack.removeView(translated);
            stack.addView(translated, 0);
        }
        if (chinese == null) loadFonts(overlay.getContext().getApplicationContext());
        format(translated, TARGET_SP[targetSize] * scale, COLORS[targetColor], true, unit);
        format(english, SOURCE_SP[sourceSize] * scale, COLORS[sourceColor], false, unit);
        GradientDrawable bg = new GradientDrawable();
        bg.setCornerRadius(7 * unit);
        bg.setColor((Math.round((100 - transparency) * 2.55f) << 24) | 0x00030609);
        overlay.setBackground(bg);
        int px = Math.round(13 * unit), py = Math.round(6 * unit);
        overlay.setPadding(px, py, px, py);
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) overlay.getLayoutParams();
        int side = Math.round(48 * unit);
        int margin = Math.round(MARGIN_DP[placement] * unit);
        lp.gravity = Gravity.CENTER_HORIZONTAL | (placement == 4 ? Gravity.TOP
                : placement == 3 ? Gravity.CENTER_VERTICAL : Gravity.BOTTOM);
        lp.setMargins(side, placement == 4 ? margin : 0, side, placement < 3 ? margin : 0);
        overlay.setLayoutParams(lp);
        overlay.setTranslationY(0);
    }

    private static void format(TextView label, float size, int color, boolean primary, float unit) {
        label.setTextSize(TypedValue.COMPLEX_UNIT_DIP, size);
        label.setTextColor(color);
        label.setIncludeFontPadding(false);
        if (android.os.Build.VERSION.SDK_INT >= 23) {
            label.setBreakStrategy(android.text.Layout.BREAK_STRATEGY_BALANCED);
        }
        label.setTypeface(primary ? chinese : latin);
        label.getPaint().setFakeBoldText(false);
        label.setLetterSpacing(primary ? .014f : .004f);
        label.setLineSpacing(0, 1.04f);
        label.setHyphenationFrequency(android.text.Layout.HYPHENATION_FREQUENCY_NONE);
        label.setShadowLayer(2.2f * unit, 0, 1.1f * unit, 0xED000000);
        label.setGravity(Gravity.CENTER);
        int gap = primary ? 0 : Math.round(4 * unit);
        label.setPadding(0, gap, 0, 0);
    }

    // Fit short overflows on one row. Preserve readability and allow wrapping for extreme cases.
    void fitLine(TextView label, String text, boolean primary, int parentWidth) {
        float density = label.getResources().getDisplayMetrics().density;
        float normal = density * (primary ? TARGET_SP[targetSize] : SOURCE_SP[sourceSize]);
        int width = parentWidth > 0 ? parentWidth : label.getResources().getDisplayMetrics().widthPixels;
        float available = Math.max(1, width - 124 * density);
        android.text.TextPaint paint = new android.text.TextPaint(label.getPaint());
        paint.setTextSize(normal);
        float measured = paint.measureText(text);
        float size = measured <= available ? normal : Math.max(.80f * normal, normal * available / measured);
        label.setTextSize(TypedValue.COMPLEX_UNIT_PX, size);
    }

    private final int[] position = new int[2];
    private View controls;

    public void liftForControls(View overlay, boolean visible) {
        float offset = 0;
        if (visible && placement != 4 && overlay.getParent() instanceof View) {
            View parent = (View) overlay.getParent();
            if (controls == null || !controls.isAttachedToWindow()) {
                controls = parent.findViewById(R.id.controls_card);
            }
            // The title can occupy one or two lines. Reserve its measured top, even at large text sizes.
            float unit = overlay.getResources().getDisplayMetrics().density;
            float ceiling = parent.getHeight() - 240 * unit;
            if (controls != null && controls.isLaidOut()) {
                controls.getLocationInWindow(position);
                int top = position[1];
                parent.getLocationInWindow(position);
                ceiling = top - position[1] - 10 * unit;
            }
            // Leave the centre of the frame clear when both controls and the title are present.
            if (ceiling < overlay.getBottom()) {
                float top = Math.max(18 * unit, Math.min(40 * unit, ceiling - overlay.getHeight()));
                offset = Math.min(0, top - overlay.getTop());
            }
        }
        overlay.setTranslationY(offset);
    }
}
