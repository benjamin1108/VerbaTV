package dev.luma.youtubetv;

import android.app.Dialog;
import android.content.res.ColorStateList;
import android.graphics.Color;
import android.graphics.drawable.ColorDrawable;
import android.graphics.drawable.StateListDrawable;
import android.os.Build;
import android.text.InputFilter;
import android.text.InputType;
import android.text.TextUtils;
import android.text.method.PasswordTransformationMethod;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.ViewGroup;
import android.view.Window;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.view.inputmethod.InputMethodManager;
import android.content.Context;
import android.widget.BaseAdapter;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ListView;
import android.widget.ProgressBar;
import android.widget.TextView;

import static dev.luma.youtubetv.StudioUi.*;

/** Focus-first TV sheets, including a secure entry surface and a paged model chooser. */
final class StudioDialogs {
    interface Pick { void take(int item); }
    interface Key { void received(String value); }

    private final StudioUi ui;
    private Dialog visible;
    private static final int[][] SELECTION = {
            {android.R.attr.state_selected},
            {android.R.attr.state_focused},
            {android.R.attr.state_pressed},
            {}};

    StudioDialogs(StudioUi ui) { this.ui = ui; }

    class Sheet {
        final Dialog dialog = new Dialog(ui.activity, android.R.style.Theme_Material_Dialog_NoActionBar);
        final LinearLayout panel = ui.strip();
        final int width;
        final TextView subtitle;
        boolean left;

        Sheet(String title, String detail, int width) {
            this.width = width;
            dialog.requestWindowFeature(Window.FEATURE_NO_TITLE);
            dialog.setCanceledOnTouchOutside(true);
            panel.setOrientation(LinearLayout.VERTICAL);
            panel.setGravity(Gravity.START);
            int pad = ui.dp(23);
            panel.setPadding(pad, pad, pad, pad);
            panel.setBackground(ui.tile(0xFF101C29, 20, 0xFF34475B));
            TextView heading = ui.line(title, 22, WHITE);
            heading.setTypeface(MEDIUM);
            panel.addView(heading, new LinearLayout.LayoutParams(-1, -2));
            subtitle = ui.text(detail, 14, SECONDARY);
            subtitle.setLineSpacing(ui.dp(3), 1);
            subtitle.setVisibility(detail.isEmpty() ? View.GONE : View.VISIBLE);
            add(subtitle, -2, 9);
            dialog.setContentView(panel);
            Window w = dialog.getWindow();
            w.setBackgroundDrawable(new ColorDrawable(Color.TRANSPARENT));
            w.addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
            w.setDimAmount(.70f);
        }

        void add(View v, int height, int top) {
            LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(-1, height < 0 ? -2 : ui.dp(height));
            p.topMargin = ui.dp(top);
            panel.addView(v, p);
        }

        TextView actions(String primary, Runnable run, String trailing, Runnable second) {
            LinearLayout buttons = ui.strip();
            TextView main = ui.button(primary, true, () -> {
                dialog.dismiss();
                run.run();
            });
            buttons.addView(main, new LinearLayout.LayoutParams(0, ui.dp(43), 1));
            if (trailing != null) {
                TextView other = ui.button(trailing, false, () -> {
                    dialog.dismiss();
                    second.run();
                });
                LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, ui.dp(43), 1);
                p.leftMargin = ui.dp(12);
                buttons.addView(other, p);
            }
            add(buttons, 46, 21);
            return main;
        }

        void show(View target) {
            if (visible != null && visible.isShowing()) visible.dismiss();
            visible = dialog;
            dialog.setOnDismissListener(ignored -> {
                if (visible == dialog) visible = null;
            });
            showNested(target);
        }

        void showNested(View target) {
            Window w = dialog.getWindow();
            if (left) {
                w.setGravity(Gravity.START | Gravity.CENTER_VERTICAL);
                WindowManager.LayoutParams p = w.getAttributes();
                p.x = Math.max(ui.dp(34), (ui.activity.getResources().getDisplayMetrics().widthPixels
                        - ui.dp(960)) / 2 + ui.dp(34));
                w.setAttributes(p);
                w.setDimAmount(.18f);
            }
            dialog.show();
            panel.setAlpha(0f);
            panel.setTranslationY(ui.dp(10));
            panel.animate().alpha(1f).translationY(0).setDuration(160)
                    .setInterpolator(new android.view.animation.DecelerateInterpolator()).start();
            w.setLayout(ui.dp(width), WindowManager.LayoutParams.WRAP_CONTENT);
            target.requestFocus();
        }
    }

    void ask(String title, String message, String primary, Runnable accept, String other, Runnable alternative) {
        Sheet sheet = new Sheet(title, message, 460);
        sheet.show(sheet.actions(primary, accept, other, alternative));
    }

    void key(String provider, boolean exists, String initialValue, Key use, Runnable clear) {
        Sheet s = new Sheet(provider + " · API 密钥", exists
                ? "已保存的密钥不会回显。输入新密钥并验证，或清除本机保存的该服务凭证。"
                : "请输入该服务的 API 密钥。验证后即可选择模型，保存时密钥会按当前账号加密保存在本机。", 548);
        LinearLayout inputRow = ui.strip();
        EditText entry = new EditText(ui.activity);
        entry.setId(View.generateViewId());
        entry.setSingleLine();
        entry.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD
                | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        entry.setTransformationMethod(PasswordTransformationMethod.getInstance());
        entry.setFilters(new InputFilter[]{new InputFilter.LengthFilter(4096)});
        entry.setSaveEnabled(false);
        if (Build.VERSION.SDK_INT >= 26) entry.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO_EXCLUDE_DESCENDANTS);
        entry.setImeOptions(EditorInfo.IME_ACTION_DONE | EditorInfo.IME_FLAG_NO_EXTRACT_UI
                | EditorInfo.IME_FLAG_NO_FULLSCREEN | EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        entry.setHint(exists ? "输入新密钥" : "输入 API 密钥");
        entry.setTextColor(WHITE);
        entry.setHintTextColor(QUIET);
        entry.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX, ui.dp(16));
        entry.setPadding(ui.dp(14), 0, ui.dp(14), 0);
        entry.setBackground(ui.tile(INK, 10, MINT));
        entry.setOnFocusChangeListener((v, on) -> v.setBackground(ui.tile(INK, 10, on ? MINT : EDGE)));
        entry.setOnClickListener(v -> {
            InputMethodManager imm = (InputMethodManager) ui.activity.getSystemService(Context.INPUT_METHOD_SERVICE);
            if (imm != null) imm.showSoftInput(entry, InputMethodManager.SHOW_IMPLICIT);
        });
        if (!TextUtils.isEmpty(initialValue)) {
            entry.setText(initialValue);
            entry.setSelection(initialValue.length());
        }
        final boolean[] revealed = {false};
        final TextView[] revealRef = new TextView[1];
        TextView reveal = ui.button("显示", false, () -> {
            revealed[0] = !revealed[0];
            int cursor = Math.max(0, entry.getSelectionEnd());
            entry.setTransformationMethod(revealed[0] ? null : PasswordTransformationMethod.getInstance());
            entry.setSelection(Math.min(cursor, entry.getText().length()));
            revealRef[0].setText(revealed[0] ? "隐藏" : "显示");
        });
        revealRef[0] = reveal;
        reveal.setId(View.generateViewId());
        entry.setNextFocusRightId(reveal.getId());
        reveal.setNextFocusLeftId(entry.getId());
        inputRow.addView(entry, new LinearLayout.LayoutParams(0, ui.dp(48), 1));
        LinearLayout.LayoutParams revealParams = new LinearLayout.LayoutParams(ui.dp(74), ui.dp(48));
        revealParams.leftMargin = ui.dp(10);
        inputRow.addView(reveal, revealParams);
        s.add(inputRow, 48, 19);
        Runnable submit = () -> {
            String value = entry.getText().toString().trim();
            if (value.isEmpty()) {
                s.subtitle.setText("请先输入密钥。");
                s.subtitle.setTextColor(ALERT);
                entry.requestFocus();
                return;
            }
            entry.getText().clear();
            s.dialog.dismiss();
            use.received(value);
        };
        TextView submitButton = s.actions("验证并获取模型", () -> {}, exists ? "清除凭证" : "取消",
                exists ? clear : () -> {});
        submitButton.setOnClickListener(v -> submit.run());
        entry.setOnEditorActionListener((v, action, event) -> {
            if (action != EditorInfo.IME_ACTION_DONE) return false;
            submit.run();
            return true;
        });
        Window window = s.dialog.getWindow();
        window.clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        window.setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
                | WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE);
        s.show(entry);
    }

    Dialog waitFor(String title, String detail, Runnable cancel) {
        Sheet s = new Sheet(title, detail, 390);
        ProgressBar bar = new ProgressBar(ui.activity, null, android.R.attr.progressBarStyleHorizontal);
        bar.setIndeterminate(true);
        bar.setIndeterminateTintList(ColorStateList.valueOf(MINT));
        s.add(bar, 9, 16);
        TextView back = ui.button("取消", false, s.dialog::cancel);
        s.add(back, 43, 15);
        s.dialog.setOnCancelListener(d -> cancel.run());
        s.show(back);
        return s.dialog;
    }

    void choose(String title, String[] names, int selected, int[] colors, Pick choose) {
        picker(title, names, selected, colors, choose, null);
    }

    void picker(String title, String[] names, int selected, int[] colors, Pick choose, Runnable refresh) {
        boolean models = refresh != null;
        Sheet s = new Sheet(title, models ? names.length + " 个可用模型    ·    左右翻页，上下选择" : "", models ? 580 : 364);
        s.left = !models;
        int page = models ? 6 : 8;
        ListView list = new ListView(ui.activity);
        list.setCacheColorHint(Color.TRANSPARENT);
        list.setDivider(null);
        list.setDividerHeight(0);
        list.setFadingEdgeLength(0);
        list.setVerticalScrollBarEnabled(names.length > page);
        list.setSelector(new ColorDrawable(Color.TRANSPARENT));
        list.setChoiceMode(ListView.CHOICE_MODE_NONE);
        list.setAdapter(new BaseAdapter() {
            @Override public int getCount() { return names.length; }
            @Override public String getItem(int i) { return names[i]; }
            @Override public long getItemId(int i) { return i; }

            @Override public View getView(int i, View recycled, ViewGroup parent) {
                LinearLayout row;
                if (recycled == null) {
                    row = ui.strip();
                    row.setLayoutParams(new ListView.LayoutParams(-1, ui.dp(43)));
                    row.setPadding(ui.dp(14), 0, ui.dp(12), 0);
                    StateListDrawable bg = new StateListDrawable();
                    bg.addState(SELECTION[0], ui.tile(0xFF1C4049, 10, MINT));
                    bg.addState(SELECTION[1], ui.tile(0xFF1C4049, 10, MINT));
                    bg.addState(SELECTION[2], ui.tile(0xFF1C4049, 10, MINT));
                    row.setBackground(bg);
                    View chip = new View(ui.activity);
                    LinearLayout.LayoutParams marker = new LinearLayout.LayoutParams(ui.dp(17), ui.dp(17));
                    marker.rightMargin = ui.dp(12);
                    row.addView(chip, marker);
                    TextView name = ui.line("", 16, WHITE);
                    name.setEllipsize(TextUtils.TruncateAt.MARQUEE);
                    name.setMarqueeRepeatLimit(-1);
                    row.addView(name, new LinearLayout.LayoutParams(0, -2, 1));
                    TextView check = ui.line("✓", 17, MINT);
                    check.setGravity(Gravity.CENTER);
                    row.addView(check, new LinearLayout.LayoutParams(ui.dp(25), -2));
                } else row = (LinearLayout) recycled;
                View chip = row.getChildAt(0);
                chip.setVisibility(colors == null ? View.GONE : View.VISIBLE);
                if (colors != null) chip.setBackground(ui.tile(colors[i], 20, 0x40FFFFFF));
                ((TextView) row.getChildAt(1)).setText(names[i]);
                row.getChildAt(2).setVisibility(i == selected ? View.VISIBLE : View.INVISIBLE);
                row.setContentDescription(names[i] + (i == selected ? "，当前选择" : ""));
                return row;
            }
        });
        list.setOnItemClickListener((v, row, i, id) -> {
            s.dialog.dismiss();
            choose.take(i);
        });
        s.add(list, 43 * Math.min(names.length, page), 14);
        TextView reload = models ? ui.button("刷新模型列表", false, () -> {
            s.dialog.dismiss();
            refresh.run();
        }) : null;
        if (models) {
            s.add(reload, 41, 12);
            reload.setOnKeyListener((v, code, event) -> {
                if (code == KeyEvent.KEYCODE_DPAD_UP) {
                    if (event.getAction() == KeyEvent.ACTION_DOWN) {
                        list.requestFocus();
                        if (names.length > 0) list.setSelection(names.length - 1);
                    }
                    return true;
                }
                return false;
            });
            list.setOnItemSelectedListener(new android.widget.AdapterView.OnItemSelectedListener() {
                @Override public void onItemSelected(android.widget.AdapterView<?> p, View v, int i, long id) {
                    s.subtitle.setText((i + 1) + " / " + names.length + "    ·    左右翻页，上下选择");
                }
                @Override public void onNothingSelected(android.widget.AdapterView<?> p) {}
            });
        }
        list.setOnKeyListener((v, code, event) -> {
            if (code == KeyEvent.KEYCODE_DPAD_UP && list.getSelectedItemPosition() <= 0) {
                return true;
            }
            if (models && code == KeyEvent.KEYCODE_DPAD_DOWN && list.getSelectedItemPosition() >= names.length - 1) {
                if (event.getAction() == KeyEvent.ACTION_DOWN) reload.requestFocus();
                return true;
            }
            boolean previous = code == KeyEvent.KEYCODE_DPAD_LEFT || code == KeyEvent.KEYCODE_PAGE_UP;
            if (!previous && code != KeyEvent.KEYCODE_DPAD_RIGHT && code != KeyEvent.KEYCODE_PAGE_DOWN) return false;
            if (event.getAction() == KeyEvent.ACTION_DOWN) {
                int index = list.getSelectedItemPosition() + (previous ? -page : page);
                list.setSelection(Math.max(0, Math.min(index, names.length - 1)));
            }
            return true;
        });
        s.show(list);
        list.setSelection(Math.max(0, selected));
    }

    void close() {
        if (visible != null) visible.dismiss();
        visible = null;
    }
}
