package dev.luma.youtubetv;

import android.app.Activity;
import android.app.AlertDialog;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.os.Bundle;
import android.text.InputType;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.Button;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;
import java.io.IOException;
import java.util.Arrays;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

public final class SettingsActivity extends Activity {
    private static final int PAGE = 0xff0f0f0f;
    private static final int TILE = 0xff272727;
    private static final int WHITE = 0xfff1f1f1;
    private static final int MUTED = 0xffb4b4b4;
    private static final String[] LANGUAGES = {
            "简体中文", "繁體中文", "English", "日本語", "한국어", "Français", "Deutsch", "Español"
    };
    private static final String[] MODE_NAMES = {"双语字幕", "仅显示译文", "关闭 AI 翻译"};
    private static final String[] MODES = {
            TranslationSettings.BILINGUAL, TranslationSettings.TRANSLATION, TranslationSettings.OFF
    };
    private static final int MODEL_INPUT = InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS;

    private String mode;
    private String language;
    private String endpoint;
    private String model;
    private String key;
    private LinearLayout list;
    private TextView error;
    private Option modeRow, languageRow, endpointRow, modelRow, keyRow;
    private final ExecutorService network = Executors.newSingleThreadExecutor();
    private ModelDirectory pendingDirectory;
    private AlertDialog loadingModels;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        getWindow().setFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN, WindowManager.LayoutParams.FLAG_FULLSCREEN);
        setResult(RESULT_CANCELED);
        TranslationSettings settings = (TranslationSettings) getLastNonConfigurationInstance();
        String loadError = "";
        if (settings == null) {
            try {
                settings = TranslationSettings.load(this);
            } catch (IOException e) {
                settings = TranslationSettings.defaults();
                loadError = "无法读取已保存的设置。请重新填写翻译服务信息。";
            }
        }
        mode = settings.mode;
        language = settings.targetLanguage;
        endpoint = settings.endpoint;
        model = settings.model;
        key = settings.apiKey;
        buildPage();
        showError(loadError);
    }

    @Override public Object onRetainNonConfigurationInstance() {
        return draft();
    }

    private TranslationSettings draft() {
        return new TranslationSettings(endpoint, key, model, language, mode);
    }

    private void buildPage() {
        ScrollView scroll = new ScrollView(this);
        scroll.setBackgroundColor(PAGE);
        scroll.setFillViewport(true);
        scroll.setFocusable(false);
        int width = getResources().getConfiguration().screenWidthDp;
        int side = dp(Math.max(20, (width - 720) / 2));
        list = new LinearLayout(this);
        list.setOrientation(LinearLayout.VERTICAL);
        list.setPadding(side, dp(24), side, dp(28));
        scroll.addView(list);
        setContentView(scroll);

        TextView title = label("AI 翻译字幕", 32, WHITE);
        title.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        list.addView(title);
        TextView detail = label("优先翻译人工英文字幕，其次翻译自动生成的英文字幕。开启后，字幕文本会发送给你选择的模型。", 16, MUTED);
        detail.setPadding(0, dp(5), 0, dp(14));
        list.addView(detail);

        modeRow = option("显示方式", modeLabel(), () -> {
            choose("显示方式", MODE_NAMES, modeIndex(), index -> {
                mode = MODES[index];
                modeRow.update(MODE_NAMES[index]);
            });
        });
        languageRow = option("翻译成", language, () -> {
            choose("翻译成", LANGUAGES, Arrays.asList(LANGUAGES).indexOf(language), index -> {
                language = LANGUAGES[index];
                languageRow.update(language);
            });
        });
        endpointRow = option("服务地址", endpoint, () -> edit("服务地址", endpoint,
                "https://api.openai.com/v1", InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_URI, value -> {
                    endpoint = value;
                    endpointRow.update(value);
                }));
        modelRow = option("模型", model, this::modelMenu);
        keyRow = option("API 密钥", maskedKey(), () -> edit("API 密钥", key, "输入服务提供的 API 密钥",
                InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD, value -> {
                    key = value;
                    keyRow.update(maskedKey());
                }));

        error = label("", 15, 0xffffb4ab);
        error.setPadding(dp(4), dp(6), dp(4), 0);
        error.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        list.addView(error);

        LinearLayout actions = new LinearLayout(this);
        actions.setOrientation(LinearLayout.HORIZONTAL);
        actions.setPadding(0, dp(12), 0, 0);
        list.addView(actions);
        action(actions, "保存", this::save);
        action(actions, "取消", this::finish);
        modeRow.view.requestFocus();
    }

    private int modeIndex() {
        int index = Arrays.asList(MODES).indexOf(mode);
        return index < 0 ? MODES.length - 1 : index;
    }

    private String modeLabel() {
        return MODE_NAMES[modeIndex()];
    }

    private String maskedKey() {
        return key.isEmpty() ? "未填写" : "••••••••";
    }

    private final class Option {
        final LinearLayout view;
        final String name;
        final TextView valueText;

        Option(LinearLayout view, String name, TextView valueText) {
            this.view = view;
            this.name = name;
            this.valueText = valueText;
        }

        void update(String value) {
            String display = value.isEmpty() ? "未填写" : value;
            valueText.setText(display);
            view.setContentDescription(name + "，" + display);
        }
    }

    private Option option(String name, String value, Runnable click) {
        LinearLayout row = new LinearLayout(this);
        row.setGravity(Gravity.CENTER_VERTICAL);
        row.setPadding(dp(18), dp(8), dp(16), dp(8));
        row.setMinimumHeight(dp(54));
        row.setFocusable(true);
        row.setOnClickListener(v -> click.run());
        TextView nameText = label(name, 17, WHITE);
        TextView valueText = label("", 16, MUTED);
        valueText.setSingleLine();
        valueText.setEllipsize(TextUtils.TruncateAt.END);
        valueText.setGravity(Gravity.END);
        TextView arrow = label("›", 23, MUTED);
        arrow.setPadding(dp(12), 0, 0, 0);
        row.addView(nameText);
        row.addView(valueText, new LinearLayout.LayoutParams(0, -2, 1f));
        row.addView(arrow);
        row.setBackground(surface(TILE, 12));
        row.setOnFocusChangeListener((v, focus) -> {
            row.setBackground(surface(focus ? WHITE : TILE, 12));
            nameText.setTextColor(focus ? Color.BLACK : WHITE);
            valueText.setTextColor(focus ? 0xff343434 : MUTED);
            arrow.setTextColor(focus ? Color.BLACK : MUTED);
        });
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, -2);
        params.topMargin = dp(4);
        list.addView(row, params);
        Option option = new Option(row, name, valueText);
        option.update(value);
        return option;
    }

    private void action(LinearLayout actions, String name, Runnable click) {
        Button button = new Button(this);
        button.setText(name);
        button.setTextSize(16);
        button.setTextColor(WHITE);
        button.setPadding(dp(22), 0, dp(22), 0);
        button.setBackground(surface(TILE, 24));
        button.setOnFocusChangeListener((v, focus) -> {
            button.setBackground(surface(focus ? WHITE : TILE, 24));
            button.setTextColor(focus ? Color.BLACK : WHITE);
        });
        button.setOnClickListener(v -> click.run());
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-2, dp(46));
        params.rightMargin = dp(8);
        actions.addView(button, params);
    }

    private interface Selection { void accept(int index); }
    private interface TextChange { void accept(String value); }

    private void modelMenu() {
        new AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert)
                .setTitle("选择翻译模型")
                .setItems(new String[]{"从服务获取模型", "手动输入模型 ID"}, (d, index) -> {
                    if (index == 0) loadModels(); else editModel();
                }).setNegativeButton("取消", null).show();
    }

    private void editModel() {
        edit("输入翻译服务的模型 ID", model, "模型 ID", MODEL_INPUT, this::selectModel);
    }

    private void selectModel(String id) {
        model = id;
        modelRow.update(id);
    }

    private void loadModels() {
        if (pendingDirectory != null) return;
        TranslationSettings config = draft();
        ModelDirectory directory = new ModelDirectory();
        pendingDirectory = directory;
        AlertDialog wait = new AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert)
                .setTitle("可用模型").setMessage("正在从翻译服务获取模型…")
                .setNegativeButton("取消", null).create();
        loadingModels = wait;
        wait.setOnDismissListener(d -> {
            if (pendingDirectory != directory) return;
            pendingDirectory = null;
            loadingModels = null;
            directory.cancel();
        });
        wait.show();
        network.execute(() -> {
            try {
                String[] ids = directory.fetch(config);
                runOnUiThread(() -> {
                    if (!closeModelRequest(directory)) return;
                    choose("可用模型", ids, Arrays.asList(ids).indexOf(model), index -> selectModel(ids[index]));
                });
            } catch (IOException e) {
                runOnUiThread(() -> {
                    if (!closeModelRequest(directory)) return;
                    String message = TextUtils.isEmpty(e.getMessage()) ? "无法连接翻译服务。" : e.getMessage();
                    new AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert)
                            .setTitle("无法获取模型").setMessage(message)
                            .setNegativeButton("返回", null)
                            .setPositiveButton("手动输入模型 ID", (d, which) -> editModel()).show();
                });
            }
        });
    }

    private boolean closeModelRequest(ModelDirectory directory) {
        if (pendingDirectory != directory || !loadingModels.isShowing() || isFinishing() || isDestroyed()) return false;
        pendingDirectory = null;
        loadingModels.dismiss();
        loadingModels = null;
        return true;
    }

    @Override protected void onStop() {
        if (loadingModels != null) loadingModels.dismiss();
        super.onStop();
    }

    @Override protected void onDestroy() {
        if (pendingDirectory != null) pendingDirectory.cancel();
        network.shutdownNow();
        super.onDestroy();
    }

    private void choose(String name, String[] choices, int selected, Selection change) {
        AlertDialog dialog = new AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert)
                .setTitle(name)
                .setSingleChoiceItems(choices, selected, (d, index) -> {
                    change.accept(index);
                    d.dismiss();
                })
                .setNegativeButton("取消", null).create();
        dialog.show();
        dialog.getListView().requestFocus();
        dialog.getListView().setSelection(Math.max(selected, 0));
    }

    private void edit(String name, String initial, String hint, int type, TextChange change) {
        AlertDialog.Builder builder = new AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert);
        EditText field = new EditText(builder.getContext());
        field.setSingleLine(true);
        field.setInputType(type);
        field.setImeOptions(EditorInfo.IME_ACTION_DONE);
        field.setSaveEnabled(false);
        field.setHint(hint);
        field.setText(initial);
        field.setSelection(initial.length());
        FrameLayout area = new FrameLayout(builder.getContext());
        area.setPadding(dp(24), dp(6), dp(24), 0);
        area.addView(field);
        AlertDialog dialog = builder.setTitle(name).setView(area)
                .setPositiveButton("确定", (d, which) -> change.accept(field.getText().toString().trim()))
                .setNegativeButton("取消", null).create();
        field.setOnEditorActionListener((v, action, event) -> {
            if (action != EditorInfo.IME_ACTION_DONE) return false;
            dialog.getButton(AlertDialog.BUTTON_POSITIVE).performClick();
            return true;
        });
        field.requestFocus();
        dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE);
        dialog.show();
    }

    private void save() {
        TranslationSettings settings = draft();
        if (!TranslationSettings.OFF.equals(mode) && key.isEmpty()) {
            showError("请填写 API 密钥以开启 AI 翻译。");
            keyRow.view.requestFocus();
            return;
        }
        try {
            settings.save(this);
            setResult(RESULT_OK);
            finish();
        } catch (IOException e) {
            String message = e.getLocalizedMessage();
            showError(TextUtils.isEmpty(message) ? "无法保存设置，请检查服务地址和模型后重试。" : message);
        }
    }

    private void showError(String message) {
        error.setVisibility(message.isEmpty() ? View.GONE : View.VISIBLE);
        error.setText(message);
    }

    private TextView label(String text, int size, int color) {
        TextView view = new TextView(this);
        view.setText(text);
        view.setTextSize(size);
        view.setTextColor(color);
        return view;
    }

    private GradientDrawable surface(int color, int radius) {
        GradientDrawable drawable = new GradientDrawable();
        drawable.setColor(color);
        drawable.setCornerRadius(dp(radius));
        return drawable;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }
}
