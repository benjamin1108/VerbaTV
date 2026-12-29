package com.liskovsoft.smartyoutubetv2.tv.ui.mod.leanback.misc;

import dev.luma.youtubetv.ChineseDisplay;
import android.content.Context;
import android.graphics.Canvas;
import android.graphics.LinearGradient;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.text.TextPaint;
import android.text.TextUtils;
import android.view.View;
import com.liskovsoft.smartyoutubetv2.common.app.models.data.Video;

/** A static layer for the wait before the first frame only. No thumbnail request or per-frame blur. */
final class OpeningScene extends View {
    private final Paint fill = new Paint(Paint.ANTI_ALIAS_FLAG);
    private final TextPaint text = new TextPaint(Paint.ANTI_ALIAS_FLAG | Paint.SUBPIXEL_TEXT_FLAG);
    private final Typeface medium = Typeface.create("sans-serif-medium", Typeface.NORMAL);
    private final Shader light = new RadialGradient(820, 115, 680, 0xff153b46, 0xff070d17, Shader.TileMode.CLAMP);
    private final Shader dark = new LinearGradient(200, 510, 825, 82, 0xf0060c16, 0x00060c16, Shader.TileMode.CLAMP);
    private final Path[] folds = new Path[3];
    private final Shader[] colors = new Shader[3];
    private String title = "", author = "";

    OpeningScene(Context context) {
        super(context);
        setFocusable(false);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        setVisibility(GONE);
        for (int i = 0; i < 3; i++) {
            float x = 494 + 118 * i;
            Path p = folds[i] = new Path();
            p.moveTo(x - 220, 554);
            p.cubicTo(x + 13, 431 - i*33, x + 64, 192 - i*42, x + 262, -12);
            p.lineTo(970, -12);
            p.lineTo(970, 554);
            p.close();
            colors[i] = new LinearGradient(x + 65, 180, x + 240, 300,
                    new int[]{0x1640c7b0, i == 1 ? 0x6a46ccbf : 0x302c89a5, 0xa10c223a, 0xe5081221},
                    new float[]{0, .30f, .65f, 1}, Shader.TileMode.CLAMP);
        }
    }

    void select(Video item) {
        title = item != null && item.getTitleFull() != null ? ChineseDisplay.title(getContext(), item.getTitleFull()).replace('\n',' ') : "";
        author = item != null && item.author != null ? ChineseDisplay.title(getContext(), item.author) : "";
        invalidate();
    }

    @Override protected void onDraw(Canvas canvas) {
        int state = canvas.save();
        canvas.scale(getWidth()/960f, getHeight()/540f);
        fill.setShader(light);
        canvas.drawRect(0,0,960,540,fill);
        for (int i = 0; i < folds.length; i++) {
            fill.setShader(colors[i]);
            canvas.drawPath(folds[i], fill);
        }
        fill.setShader(dark);
        canvas.drawRect(0,0,960,540,fill);
        text.setColor(0xfff0f5f9);
        text.setTypeface(medium);
        text.setTextSize(28f);
        String heading = title.isEmpty() ? "Verba TV" : title;
        canvas.drawText(TextUtils.ellipsize(heading, text, 790, TextUtils.TruncateAt.END).toString(), 62, 409, text);
        if (!author.isEmpty() && !title.isEmpty()) {
            text.setTextSize(15f);
            text.setTypeface(Typeface.DEFAULT);
            text.setColor(0xffacbeca);
            canvas.drawText(TextUtils.ellipsize(author, text, 650, TextUtils.TruncateAt.END).toString(), 63, 442, text);
        }
        canvas.restoreToCount(state);
    }
}
