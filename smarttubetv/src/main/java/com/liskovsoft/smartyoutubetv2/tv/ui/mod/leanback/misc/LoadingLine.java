package com.liskovsoft.smartyoutubetv2.tv.ui.mod.leanback.misc;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.os.SystemClock;
import android.view.View;

/** Draw only while visible. No repeating animator or reference to the player. */
final class LoadingLine extends View {
    private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);

    LoadingLine(Context context) {
        super(context);
        setFocusable(false);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        paint.setStrokeCap(Paint.Cap.ROUND);
    }

    @Override protected void onDraw(Canvas canvas) {
        float h = getHeight(), y = h * .5f, thickness = h * .24f;
        float start = h * .4f, end = getWidth() - start;
        paint.setStrokeWidth(thickness + 2);
        paint.setColor(0x8a08121c);
        canvas.drawLine(start, y, end, y, paint);
        paint.setStrokeWidth(thickness);
        paint.setColor(0x65d6eeee);
        canvas.drawLine(start, y, end, y, paint);
        double phase = (SystemClock.uptimeMillis() % 1640L) * Math.PI / 820;
        float length = (float) ((end - start) * (.17 + .20 * Math.abs(Math.sin(phase))));
        float x = start + (end - start - length) * (float)(.5 - .5 * Math.cos(phase));
        paint.setColor(0xff5ee8d1);
        canvas.drawLine(x, y, x + length, y, paint);
        if (isShown() && getWindowVisibility() == VISIBLE) postInvalidateOnAnimation();
    }
}
