package dev.luma.youtubetv;

import android.content.Context;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.Path;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.view.View;
import android.widget.TextView;

final class HomeStyle {
    static final int BACK = 0xff0f0f0f, TILE = 0xff272727, WHITE = 0xfff1f1f1, GRAY = 0xffaaaaaa;

    static int dp(Context c, int size) {
        return Math.round(size * c.getResources().getDisplayMetrics().density);
    }

    static TextView text(Context c, String value, int size, int color, boolean medium) {
        TextView label = new TextView(c);
        label.setText(value);
        label.setTextSize(size);
        label.setTextColor(color);
        label.setIncludeFontPadding(false);
        label.setTypeface(Typeface.create(medium ? "sans-serif-medium" : "sans-serif", Typeface.NORMAL));
        return label;
    }

    static GradientDrawable shape(Context c, int color, int radius) {
        GradientDrawable drawable = new GradientDrawable();
        drawable.setColor(color);
        drawable.setCornerRadius(dp(c, radius));
        return drawable;
    }

    enum Symbol { HOME, SUBS, SEARCH, OPTIONS, ACCOUNT, YOUTUBE }

    static final class Icon extends View {
        private final Symbol symbol;
        private final Paint paint = new Paint(Paint.ANTI_ALIAS_FLAG);
        private final Path path = new Path();
        private int color = WHITE;

        Icon(Context context, Symbol symbol) {
            super(context);
            this.symbol = symbol;
            paint.setStrokeCap(Paint.Cap.ROUND);
            paint.setStrokeJoin(Paint.Join.ROUND);
            setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO);
        }

        void tint(int color) {
            this.color = color;
            invalidate();
        }

        @Override protected void onDraw(Canvas canvas) {
            canvas.save();
            canvas.scale(getWidth() / 24f, getHeight() / 24f);
            paint.setColor(color);
            paint.setStyle(Paint.Style.STROKE);
            paint.setStrokeWidth(1.8f);
            switch (symbol) {
                case HOME:
                    line(canvas, true, 2, 11, 12, 3, 22, 11, 20, 11, 20, 21, 14, 21,
                            14, 15, 10, 15, 10, 21, 4, 21, 4, 11);
                    break;
                case SUBS:
                    canvas.drawLine(7, 2.5f, 17, 2.5f, paint);
                    canvas.drawLine(4, 5.7f, 20, 5.7f, paint);
                    canvas.drawRoundRect(2, 9, 22, 21, 2, 2, paint);
                    paint.setStyle(Paint.Style.FILL);
                    line(canvas, true, 10, 11.8f, 15.5f, 15, 10, 18.2f);
                    break;
                case SEARCH:
                    canvas.drawCircle(10, 10, 6.7f, paint);
                    canvas.drawLine(15, 15, 21, 21, paint);
                    break;
                case OPTIONS:
                    path.reset();
                    for (int i = 0; i < 32; i++) {
                        double angle = Math.PI * i / 16;
                        double r = i % 4 == 0 || i % 4 == 3 ? 8.5 : 10.5;
                        float x = 12 + (float) (r * Math.cos(angle)), y = 12 + (float) (r * Math.sin(angle));
                        if (i == 0) path.moveTo(x, y); else path.lineTo(x, y);
                    }
                    path.close();
                    canvas.drawPath(path, paint);
                    canvas.drawCircle(12, 12, 3.3f, paint);
                    break;
                case ACCOUNT:
                    canvas.drawCircle(12, 7.5f, 4.1f, paint);
                    canvas.drawArc(3, 13, 21, 27, 180, 180, false, paint);
                    break;
                case YOUTUBE:
                    paint.setStyle(Paint.Style.FILL);
                    paint.setColor(0xffff0033);
                    canvas.drawRoundRect(0, 3, 24, 21, 5, 5, paint);
                    paint.setColor(Color.WHITE);
                    line(canvas, true, 10, 8, 16.5f, 12, 10, 16);
                    break;
            }
            canvas.restore();
        }

        private void line(Canvas canvas, boolean close, float... coords) {
            path.reset();
            path.moveTo(coords[0], coords[1]);
            for (int i = 2; i < coords.length; i += 2) path.lineTo(coords[i], coords[i + 1]);
            if (close) path.close();
            canvas.drawPath(path, paint);
        }
    }
}
