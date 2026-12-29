package dev.luma.youtubetv;

import android.graphics.drawable.GradientDrawable;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import com.liskovsoft.smartyoutubetv2.tv.R;

import static dev.luma.youtubetv.StudioUi.*;

/** A local example. Editing type, placement or language never calls a translation provider. */
final class StudioPreview {
    static final String[] LANGUAGES = {
            "简体中文", "繁體中文", "English", "日本語", "한국어", "Français", "Deutsch", "Español"
    };
    private static final String SOURCE = "At dusk, the lighthouse comes alive";
    private static final String[] SAMPLES = {
            "暮色降临，灯塔亮了。", "暮色降臨，燈塔亮了。", SOURCE, "夕暮れに灯台が輝き始める。",
            "해 질 녘, 등대가 빛나기 시작한다.", "Au crépuscule, le phare s’allume.",
            "In der Dämmerung leuchtet der Leuchtturm.", "Al anochecer, se enciende el faro."
    };
    private final StudioUi ui;
    private final FrameLayout screen;
    private final LinearLayout stack;
    private CaptionStyle current;
    private boolean full;
    private String tagText;
    private final TextView target, original, previewLabel, title, body, hint;

    StudioPreview(StudioUi ui, FrameLayout page) {
        this.ui = ui;
        screen = new FrameLayout(ui.activity);
        screen.setBackground(ui.tile(0xFF132433, 17, 0));
        screen.setClipToOutline(true);
        ImageView image = new ImageView(ui.activity);
        image.setImageResource(R.drawable.verba_preview);
        image.setScaleType(ImageView.ScaleType.CENTER_CROP);
        screen.addView(image, new FrameLayout.LayoutParams(-1, -1));
        View light = new View(ui.activity);
        light.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                new int[]{0x18031018, 0x00031018, 0x44031018}));
        screen.addView(light, new FrameLayout.LayoutParams(-1, -1));
        stack = new LinearLayout(ui.activity);
        stack.setOrientation(LinearLayout.VERTICAL);
        stack.setGravity(Gravity.CENTER);
        target = ui.text("", 16, WHITE);
        original = ui.text(SOURCE, 11, WHITE);
        stack.addView(target, new LinearLayout.LayoutParams(-2, -2));
        stack.addView(original, new LinearLayout.LayoutParams(-2, -2));
        screen.addView(stack, new FrameLayout.LayoutParams(-2, -2));
        previewLabel = ui.line("", 12, WHITE);
        previewLabel.setBackground(ui.tile(0xA3061019, 8, 0x24FFFFFF));
        previewLabel.setPadding(ui.dp(10), ui.dp(5), ui.dp(10), ui.dp(5));
        FrameLayout.LayoutParams tag = new FrameLayout.LayoutParams(-2, -2);
        tag.leftMargin = ui.dp(15);
        tag.topMargin = ui.dp(14);
        screen.addView(previewLabel, tag);
        screen.setForeground(ui.tile(0, 17, 0x27E0FFFF));
        ui.place(page, screen, 428, 82, 496, 279);

        title = ui.line("", 18, WHITE);
        title.setTypeface(MEDIUM);
        ui.place(page, title, 430, 376, 492, 29);
        body = ui.text("", 14, SECONDARY);
        body.setLineSpacing(ui.dp(3), 1);
        body.setGravity(Gravity.TOP | Gravity.START);
        body.setMaxLines(3);
        ui.place(page, body, 430, 410, 492, 60);
        hint = ui.line("", 13, QUIET);
        ui.place(page, hint, 430, 475, 492, 24);
    }

    void update(CaptionStyle style, int language, String mode, boolean editingStyle) {
        boolean off = TranslationSettings.OFF.equals(mode);
        boolean single = TranslationSettings.TRANSLATION.equals(mode);
        current = style;
        tagText = off ? "字幕预览  ·  翻译已关闭" : "字幕预览";
        previewLabel.setText(tagText);
        FrameLayout.LayoutParams tag = (FrameLayout.LayoutParams) previewLabel.getLayoutParams();
        tag.gravity = (style.placement == 4 ? Gravity.BOTTOM : Gravity.TOP) | Gravity.START;
        tag.bottomMargin = ui.dp(14);
        previewLabel.setLayoutParams(tag);
        stack.setVisibility(off && !editingStyle ? View.GONE : View.VISIBLE);
        target.setText(CaptionText.display(SAMPLES[language]));
        original.setVisibility(single ? View.GONE : View.VISIBLE);
        style.apply(stack, original, target, ui.previewScale());
    }

    boolean isFull() { return full; }

    void fullScreen(boolean enable) {
        full = enable;
        screen.bringToFront();
        screen.setClipToOutline(!full);
        screen.setForeground(full ? null : ui.tile(0, 17, 0x27E0FFFF));
        FrameLayout.LayoutParams lp = (FrameLayout.LayoutParams) screen.getLayoutParams();
        lp.width = ui.dp(full ? 960 : 496);
        lp.height = ui.dp(full ? 540 : 279);
        lp.leftMargin = ui.dp(full ? 0 : 428);
        lp.topMargin = ui.dp(full ? 0 : 82);
        screen.setLayoutParams(lp);
        previewLabel.setText(full ? "全屏预览  ·  按返回键退出" : tagText);
        current.apply(stack, original, target, full ? 1f : ui.previewScale());
    }

    void explain(String heading, String paragraph, String keys) {
        title.setText(heading);
        body.setText(paragraph);
        hint.setText(keys + "       播放键   全屏预览");
    }
}
