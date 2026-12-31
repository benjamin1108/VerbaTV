package dev.luma.youtubetv;

import android.app.Activity;
import android.graphics.Canvas;
import android.graphics.Paint;
import android.graphics.RadialGradient;
import android.graphics.Shader;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

/** Shared TV design units, focus treatments and geometry for the caption workspace. */
final class StudioUi {
    static final int INK = 0xFF080E17, WHITE = 0xFFF4F8FA, MINT = 0xFF5DE8D0,
            SECONDARY = 0xFFB5C3D3, QUIET = 0xFFA1B3C8, EDGE = 0xFF263446, ALERT = 0xFFFFAA90;
    static final Typeface MEDIUM = Typeface.create("sans-serif-medium", Typeface.NORMAL);
    final Activity activity;
    private final float pixels;
    private final float ratio;

    StudioUi(Activity activity) {
        this.activity = activity;
        android.content.res.Configuration c = activity.getResources().getConfiguration();
        ratio = Math.min(c.screenWidthDp / 960f, c.screenHeightDp / 540f);
        pixels = activity.getResources().getDisplayMetrics().density * ratio;
    }

    int dp(float n) { return Math.round(n * pixels); }
    float previewScale() { return ratio * 496 / 960f; }

    FrameLayout canvas() {
        FrameLayout root = new FrameLayout(activity);
        root.addView(new View(activity) {
            final Paint paint = new Paint();
            @Override protected void onSizeChanged(int w, int h, int ow, int oh) {
                if (w == 0) return;
                paint.setShader(new RadialGradient(w * .78f, h * .2f, w * .65f,
                        new int[]{0xFF183140, 0xFF0E1A29, 0xFF080E17}, null, Shader.TileMode.CLAMP));
            }
            @Override protected void onDraw(Canvas canvas) {
                canvas.drawRect(0, 0, getWidth(), getHeight(), paint);
            }
        }, new FrameLayout.LayoutParams(-1, -1));
        FrameLayout page = new FrameLayout(activity);
        page.setLayoutDirection(View.LAYOUT_DIRECTION_LTR);
        root.addView(page, new FrameLayout.LayoutParams(dp(960), dp(540), Gravity.CENTER));
        activity.setContentView(root);
        return page;
    }

    void place(FrameLayout host, View view, int x, int y, int w, int h) {
        FrameLayout.LayoutParams p = new FrameLayout.LayoutParams(dp(w), dp(h));
        p.leftMargin = dp(x);
        p.topMargin = dp(y);
        host.addView(view, p);
    }

    TextView text(String msg, float size, int color) {
        TextView t = new TextView(activity);
        t.setText(msg);
        t.setTextColor(color);
        t.setTextSize(TypedValue.COMPLEX_UNIT_PX, dp(size));
        t.setIncludeFontPadding(false);
        t.setGravity(Gravity.CENTER_VERTICAL);
        return t;
    }

    TextView line(String msg, float size, int color) {
        TextView t = text(msg, size, color);
        t.setSingleLine();
        t.setEllipsize(TextUtils.TruncateAt.END);
        return t;
    }

    LinearLayout strip() {
        LinearLayout v = new LinearLayout(activity);
        v.setGravity(Gravity.CENTER_VERTICAL);
        return v;
    }

    GradientDrawable tile(int color, float radius, int edge) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(color);
        d.setCornerRadius(dp(radius));
        if (edge != 0) d.setStroke(Math.max(dp(1), 1), edge);
        return d;
    }

    TextView button(String title, boolean main, Runnable action) {
        TextView b = line(title, 16, main ? MINT : WHITE);
        b.setTypeface(MEDIUM);
        b.setGravity(Gravity.CENTER);
        b.setFocusable(true);
        b.setOnClickListener(v -> action.run());
        b.setOnFocusChangeListener((v, on) -> {
            b.setBackground(tile(on ? MINT : main ? 0xFF163A40 : 0xFF192638, 12, on ? MINT : EDGE));
            b.setTextColor(on ? INK : main ? MINT : WHITE);
            animate(v, on);
        });
        b.setBackground(tile(main ? 0xFF163A40 : 0xFF192638, 12, EDGE));
        return b;
    }

    void animate(View v, boolean focus) {
        float scale = focus ? 1.018f : 1f;
        v.animate().scaleX(scale).scaleY(scale).setDuration(125).start();
    }

    /** A small outline mark for captions, with an inset four-point translation star. */
    View captionMark() {
        return new View(activity) {
            final Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
            @Override protected void onDraw(Canvas c) {
                c.save();
                c.scale(getWidth() / 36f, getHeight() / 36f);
                p.setColor(MINT);
                p.setStyle(Paint.Style.STROKE);
                p.setStrokeWidth(2.5f);
                p.setStrokeCap(Paint.Cap.ROUND);
                c.drawRoundRect(2, 7, 31, 31, 5.5f, 5.5f, p);
                c.drawLine(8, 18, 15, 18, p);
                c.drawLine(8, 24, 12, 24, p);
                c.drawLine(17, 24, 25, 24, p);
                p.setStyle(Paint.Style.FILL);
                p.setColor(INK);
                c.drawCircle(27, 8, 9, p);
                p.setColor(MINT);
                android.graphics.Path star = new android.graphics.Path();
                star.moveTo(27, 0);
                star.quadTo(28, 7, 35, 8);
                star.quadTo(28, 9, 27, 16);
                star.quadTo(26, 9, 19, 8);
                star.quadTo(26, 7, 27, 0);
                c.drawPath(star, p);
                c.restore();
            }
        };
    }

    /** Deliberate contrast between current selection and navigation focus. */
    final class Row {
        final LinearLayout view = strip();
        final TextView title, value;
        private final TextView left, right;
        private final View dot;
        private android.widget.Switch toggle;
        private final Runnable focus;

        Row(String name, boolean step, Runnable focus, Runnable open, Step adjust) {
            this.focus = focus;
            view.setFocusable(true);
            view.setOnClickListener(v -> open.run());
            view.setPadding(dp(15), 0, dp(12), 0);
            title = line(name, 16, WHITE);
            title.setTypeface(MEDIUM);
            value = line("", 15, SECONDARY);
            value.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
            value.setEllipsize(TextUtils.TruncateAt.MIDDLE);
            left = line("‹", 21, QUIET);
            right = line("›", 21, QUIET);
            left.setGravity(Gravity.CENTER);
            right.setGravity(Gravity.CENTER);
            dot = new View(activity);
            view.addView(title, new LinearLayout.LayoutParams(-2, -2));
            View gap = new View(activity);
            view.addView(gap, new LinearLayout.LayoutParams(dp(10), 1, 1));
            view.addView(left, new LinearLayout.LayoutParams(dp(22), -1));
            left.setVisibility(step ? View.VISIBLE : View.GONE);
            LinearLayout.LayoutParams marker = new LinearLayout.LayoutParams(dp(15), dp(15));
            marker.rightMargin = dp(7);
            view.addView(dot, marker);
            dot.setVisibility(View.GONE);
            view.addView(value, new LinearLayout.LayoutParams(-2, -2));
            value.setMaxWidth(dp(step ? 180 : 210));
            view.addView(right, new LinearLayout.LayoutParams(dp(22), -1));
            view.setOnFocusChangeListener((v, on) -> highlight(on));
            if (step) view.setOnKeyListener((v, code, event) -> {
                if (code != android.view.KeyEvent.KEYCODE_DPAD_LEFT
                        && code != android.view.KeyEvent.KEYCODE_DPAD_RIGHT) return false;
                if (event.getAction() == android.view.KeyEvent.ACTION_DOWN
                        && (event.getRepeatCount() == 0 || event.getRepeatCount() % 3 == 0)) {
                    adjust.move(code == android.view.KeyEvent.KEYCODE_DPAD_RIGHT ? 1 : -1);
                }
                return true;
            });
        }

        void addSwitch() {
            left.setVisibility(View.GONE);
            right.setVisibility(View.GONE);
            toggle = new android.widget.Switch(activity);
            toggle.setFocusable(false);
            toggle.setClickable(false);
            toggle.setImportantForAccessibility(View.IMPORTANT_FOR_ACCESSIBILITY_NO);
            view.addView(toggle, new LinearLayout.LayoutParams(-2, -2));
        }

        void setChecked(boolean checked) {
            set(checked ? "开" : "关", null);
            toggle.setChecked(checked);
        }

        void set(String label, Integer color) {
            value.setText(label);
            view.setContentDescription(title.getText() + "，" + label);
            dot.setVisibility(color == null ? View.GONE : View.VISIBLE);
            if (color != null) dot.setBackground(tile(color, 20, 0x3AFFFFFF));
        }

        private void highlight(boolean on) {
            view.setBackground(on ? tile(0xFF15363E, 11, MINT) : null);
            title.setTextColor(on ? WHITE : 0xFFE3EBF3);
            value.setTextColor(on ? MINT : SECONDARY);
            left.setTextColor(on ? MINT : 0xFF667D91);
            right.setTextColor(on ? MINT : 0xFF667D91);
            // Keep the complete focus outline within the group's clipping bounds.
            float scale = on ? 1f : .986f;
            view.animate().scaleX(scale).scaleY(scale).setDuration(125).start();
            if (on) focus.run();
        }
    }

    interface Step { void move(int delta); }
}
