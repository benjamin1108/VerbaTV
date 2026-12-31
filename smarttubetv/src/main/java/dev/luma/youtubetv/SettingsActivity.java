package dev.luma.youtubetv;

import android.app.Activity;
import android.app.Dialog;
import android.content.Context;
import android.os.Bundle;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import com.liskovsoft.sharedutils.locale.LocaleContextWrapper;
import com.liskovsoft.sharedutils.locale.LocaleUpdater;
import com.liskovsoft.smartyoutubetv2.common.misc.GlobalKeyTranslator;
import com.liskovsoft.smartyoutubetv2.common.misc.MotherActivity;

import java.io.IOException;
import java.util.Arrays;
import java.util.EnumMap;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import dev.luma.youtubetv.TranslationSettings.Profile;
import dev.luma.youtubetv.TranslationSettings.Provider;

import static dev.luma.youtubetv.StudioUi.*;

/** TV caption settings. Editing is local until Save. No credentials go into a Bundle or Intent. */
public final class SettingsActivity extends Activity {
    private enum Field {
        PROVIDER("服务商"), KEY("API 密钥"), MODEL("翻译模型"), MODE("显示方式"), LANGUAGE("译文语言"), REVIEW("全局精校"),
        TARGET_COLOR("译文颜色"), SOURCE_COLOR("原文颜色"), TARGET_SIZE("译文字号"),
        SOURCE_SIZE("原文字号"), PLACEMENT("字幕位置"), AVOID("避让播放控件"), ALPHA("背景透明度");
        final String label;
        Field(String label) { this.label = label; }
    }

    private static final Field[][] SECTIONS = {
            {Field.PROVIDER, Field.KEY, Field.MODEL, Field.MODE, Field.LANGUAGE, Field.REVIEW},
            {Field.TARGET_COLOR, Field.SOURCE_COLOR, Field.TARGET_SIZE, Field.SOURCE_SIZE, Field.PLACEMENT, Field.AVOID, Field.ALPHA}
    };
    private static final String[] MODES = {
            TranslationSettings.BILINGUAL, TranslationSettings.TRANSLATION, TranslationSettings.OFF
    };
    private static final String[] MODE_NAMES = {"双语字幕", "仅显示译文", "关闭翻译"};
    private static final String[] OPACITIES = {"0%", "10%", "20%", "30%", "40%", "50%",
            "60%", "70%", "80%", "90%", "100%"};
    private static final Provider[] PROVIDERS = Provider.values();
    private static final String[] PROVIDER_NAMES = new String[PROVIDERS.length];
    private static final String OPTIONS = "←  →   调整       确定   展开选项       返回   退出";
    private static final String OPEN = "↑  ↓   移动       确定   打开       返回   退出";
    static {
        for (int i = 0; i < PROVIDERS.length; i++) PROVIDER_NAMES[i] = PROVIDERS[i].label;
    }

    private static final class Draft {
        final Profile profile;
        Provider provider;
        CaptionStyle style;
        int language, mode, tab;
        boolean changed, reviewEnabled;

        Draft(Profile profile, CaptionStyle style) {
            this.profile = profile;
            this.style = style;
            TranslationSettings active = profile.active();
            provider = active.provider;
            reviewEnabled = active.reviewEnabled;
            mode = Math.max(0, Arrays.asList(MODES).indexOf(active.mode));
            language = Math.max(0, Arrays.asList(StudioPreview.LANGUAGES).indexOf(active.targetLanguage));
        }

        TranslationSettings current() { return profile.get(provider); }
    }

    private final ExecutorService worker = Executors.newSingleThreadExecutor();
    private final EnumMap<Field, StudioUi.Row> rows = new EnumMap<>(Field.class);
    private final TextView[] tabs = new TextView[2];
    private final FrameLayout[] panels = new FrameLayout[2];
    private StudioUi ui;
    private StudioDialogs dialogs;
    private StudioPreview preview;
    private TextView status, save, resetStyle, secondary;
    private FrameLayout page;
    private Draft draft;
    private ModelDirectory pending;
    private PhoneDialog phone;
    private Dialog waiting;
    private GlobalKeyTranslator keyTranslator;
    private boolean saving;
    private boolean checkOnStart;

    @Override protected void attachBaseContext(Context base) {
        Context wrapped = base == null ? null
                : LocaleContextWrapper.wrap(base, LocaleUpdater.getSavedLocale(base), MotherActivity.getCachedDisplayMetrics());
        super.attachBaseContext(wrapped);
    }

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        setResult(RESULT_CANCELED);
        keyTranslator = new GlobalKeyTranslator(this);
        keyTranslator.apply();
        ui = new StudioUi(this);
        dialogs = new StudioDialogs(ui);
        page = ui.canvas();
        TextView loading = ui.line("正在读取字幕设置…", 16, SECONDARY);
        loading.setGravity(Gravity.CENTER);
        ui.place(page, loading, 180, 246, 600, 48);
        Draft retained = (Draft) getLastNonConfigurationInstance();
        worker.execute(() -> {
            try {
                Draft initial;
                if (retained != null && retained.profile.accountId.equals(TranslationSettings.accountId(this))) {
                    initial = retained;
                } else {
                    Profile profile = TranslationSettings.profile(this);
                    initial = new Draft(profile, CaptionStyle.load(this, profile.accountId));
                }
                runOnUiThread(() -> {
                    if (isDestroyed() || isFinishing()) return;
                    page.removeView(loading);
                    draft = initial;
                    buildPage();
                });
            } catch (IOException | RuntimeException e) {
                runOnUiThread(() -> {
                    if (isDestroyed() || isFinishing()) return;
                    loading.setText("未能读取当前账号的字幕设置");
                    TextView retry = ui.button("重新加载", true, this::recreate);
                    ui.place(page, retry, 401, 305, 158, 44);
                    retry.requestFocus();
                });
            }
        });
    }

    @Override public Object onRetainNonConfigurationInstance() { return saving ? null : draft; }

    private void buildPage() {
        ui.place(page, ui.captionMark(), 37, 24, 34, 34);
        TextView title = ui.line("AI 双语字幕", 27, WHITE);
        title.setTypeface(MEDIUM);
        ui.place(page, title, 83, 16, 282, 51);
        LinearLayout identity = ui.strip();
        identity.setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
        status = ui.line("", 14, SECONDARY);
        status.setMaxWidth(ui.dp(302));
        identity.addView(status, new LinearLayout.LayoutParams(-2, -2));
        View rule = new View(this);
        rule.setBackgroundColor(0xFF44576A);
        LinearLayout.LayoutParams divider = new LinearLayout.LayoutParams(ui.dp(1), ui.dp(19));
        divider.leftMargin = divider.rightMargin = ui.dp(16);
        identity.addView(rule, divider);
        TextView account = ui.line("当前账号   " + draft.profile.accountLabel, 14, WHITE);
        account.setMaxWidth(ui.dp(191));
        identity.addView(account, new LinearLayout.LayoutParams(-2, -2));
        ui.place(page, identity, 397, 23, 527, 35);
        preview = new StudioPreview(ui, page);

        View track = new View(this);
        track.setBackground(ui.tile(0xFF111F2C, 12, EDGE));
        ui.place(page, track, 36, 81, 358, 46);
        for (int i = 0; i < 2; i++) {
            final int tab = i;
            TextView t = tabs[i] = ui.line(i == 0 ? "翻译服务" : "字幕样式", 16, WHITE);
            t.setGravity(Gravity.CENTER);
            t.setTypeface(MEDIUM);
            t.setId(View.generateViewId());
            t.setFocusable(true);
            t.setOnFocusChangeListener((v, on) -> {
                if (on) switchTab(tab);
                else paintTabs();
            });
            t.setOnClickListener(v -> {
                switchTab(tab);
                rows.get(SECTIONS[tab][0]).view.requestFocus();
            });
            ui.place(page, t, 40 + i * 176, 85, 174, 38);
            panels[i] = new FrameLayout(this);
            panels[i].setClipChildren(false);
            ui.place(page, panels[i], 36, 137, 358, 296);
        }
        tabs[0].setNextFocusLeftId(tabs[0].getId());
        tabs[0].setNextFocusRightId(tabs[1].getId());
        tabs[1].setNextFocusLeftId(tabs[0].getId());
        tabs[1].setNextFocusRightId(tabs[1].getId());

        save = ui.button("保存并返回", true, this::save);
        resetStyle = ui.button("默认样式", false, () -> dialogs.ask(
                "恢复默认字幕样式？",
                "还原字幕颜色、字号、位置、控件避让和背景透明度。当前翻译服务、模型与密钥不会改变。",
                "恢复默认", () -> {
                    draft.style = new CaptionStyle();
                    draft.changed = true;
                    render();
                    preview.explain("已恢复默认样式", "保存后生效，翻译服务和密钥保持不变。", OPEN);
                }, "取消", () -> {}));
        secondary = ui.button("取消", false, this::onBackPressed);
        save.setId(View.generateViewId());
        resetStyle.setId(View.generateViewId());
        secondary.setId(View.generateViewId());
        ui.place(page, save, 36, 456, 218, 46);
        ui.place(page, resetStyle, 190, 456, 104, 46);
        ui.place(page, secondary, 265, 456, 129, 46);
        save.setOnFocusChangeListener(actionListener(save, 0));
        resetStyle.setOnFocusChangeListener(actionListener(resetStyle, 1));
        secondary.setOnFocusChangeListener(actionListener(secondary, 2));

        for (int tab = 0; tab < 2; tab++) {
            Field[] items = SECTIONS[tab];
            int height = 296 / items.length;
            for (int n = 0; n < items.length; n++) {
                Field field = items[n];
                StudioUi.Row r = ui.new Row(field.label, choices(field) != null, () -> explain(field),
                        () -> open(field), delta -> step(field, delta));
                if (field == Field.AVOID || field == Field.REVIEW) r.addSwitch();
                r.view.setId(View.generateViewId());
                if (n == 0) {
                    r.view.setNextFocusUpId(tabs[tab].getId());
                    tabs[tab].setNextFocusDownId(r.view.getId());
                } else {
                    View separator = new View(this);
                    separator.setBackgroundColor(0x8A263446);
                    ui.place(panels[tab], separator, 14, height * n - 2, 330, 1);
                }
                if (n == items.length - 1) r.view.setNextFocusDownId(save.getId());
                rows.put(field, r);
                ui.place(panels[tab], r.view, 0, height * n, 358, height - 4);
            }
        }
        switchTab(draft.tab);
        rows.get(SECTIONS[draft.tab][0]).view.requestFocus();
    }

    private View.OnFocusChangeListener actionListener(TextView action, int role) {
        View.OnFocusChangeListener standard = action.getOnFocusChangeListener();
        return (v, focused) -> {
            standard.onFocusChange(v, focused);
            if (!focused) return;
            if (role == 0) preview.explain("保存到当前账号",
                    "此电视会记住你为每个服务配置的密钥和模型。开启后，英文字幕将发往所选的翻译服务，可能产生费用。", OPEN);
            else if (role == 1) preview.explain("恢复默认样式", "还原字幕颜色、字号、位置和背景。翻译服务不受影响。", OPEN);
            else preview.explain("取消并返回", draft != null && draft.changed ? "若有未保存修改，将询问是否保存或放弃。" : "退出并保留上次保存的设置。", OPEN);
        };
    }

    private void switchTab(int tab) {
        draft.tab = tab;
        panels[tab].setVisibility(View.VISIBLE);
        panels[1 - tab].setVisibility(View.GONE);
        boolean styleTab = tab == 1;
        resetStyle.setVisibility(styleTab ? View.VISIBLE : View.GONE);
        FrameLayout.LayoutParams saveLayout = (FrameLayout.LayoutParams) save.getLayoutParams();
        saveLayout.width = ui.dp(styleTab ? 146 : 218);
        save.setLayoutParams(saveLayout);
        FrameLayout.LayoutParams cancelLayout = (FrameLayout.LayoutParams) secondary.getLayoutParams();
        cancelLayout.leftMargin = ui.dp(styleTab ? 302 : 265);
        cancelLayout.width = ui.dp(styleTab ? 92 : 129);
        secondary.setLayoutParams(cancelLayout);
        save.setNextFocusLeftId(save.getId());
        save.setNextFocusRightId(styleTab ? resetStyle.getId() : secondary.getId());
        resetStyle.setNextFocusLeftId(save.getId());
        resetStyle.setNextFocusRightId(secondary.getId());
        secondary.setNextFocusLeftId(styleTab ? resetStyle.getId() : save.getId());
        secondary.setNextFocusRightId(secondary.getId());
        Field[] fields = SECTIONS[tab];
        int last = rows.get(fields[fields.length - 1]).view.getId();
        save.setNextFocusUpId(last);
        resetStyle.setNextFocusUpId(last);
        secondary.setNextFocusUpId(last);
        paintTabs();
        render();
        preview.explain(tab == 0 ? "翻译服务" : "字幕样式",
                tab == 0 ? "分别保存百炼与 Gemini 的密钥和模型，切换服务时无需重新输入。"
                        : "分别调整两行字幕的颜色和字号。右侧画面会随设置实时变化。",
                "←  →   切换分组       ↓   进入设置");
    }

    private void paintTabs() {
        for (int i = 0; i < tabs.length; i++) {
            TextView v = tabs[i];
            boolean on = v.hasFocus(), selected = draft.tab == i;
            v.setBackground(ui.tile(on ? MINT : selected ? 0xFF213945 : 0, 9, 0));
            v.setTextColor(on ? INK : selected ? MINT : SECONDARY);
        }
    }

    private String[] choices(Field f) {
        switch (f) {
            case PROVIDER: return PROVIDER_NAMES;
            case MODE: return MODE_NAMES;
            case LANGUAGE: return StudioPreview.LANGUAGES;
            case TARGET_COLOR: case SOURCE_COLOR: return CaptionStyle.COLOR_NAMES;
            case TARGET_SIZE: case SOURCE_SIZE: return CaptionStyle.SIZES;
            case PLACEMENT: return CaptionStyle.PLACEMENTS;
            case REVIEW: case AVOID: return new String[]{"关", "开"};
            case ALPHA: return OPACITIES;
            default: return null;
        }
    }

    private int index(Field f) {
        switch (f) {
            case PROVIDER: return draft.provider.ordinal();
            case MODE: return draft.mode;
            case LANGUAGE: return draft.language;
            case TARGET_COLOR: return draft.style.targetColor;
            case SOURCE_COLOR: return draft.style.sourceColor;
            case TARGET_SIZE: return draft.style.targetSize;
            case SOURCE_SIZE: return draft.style.sourceSize;
            case PLACEMENT: return draft.style.placement;
            case REVIEW: return draft.reviewEnabled ? 1 : 0;
            case AVOID: return draft.style.avoidControls ? 1 : 0;
            case ALPHA: return draft.style.transparency / 10;
            default: return 0;
        }
    }

    private void step(Field f, int delta) {
        int n = choices(f).length, next = index(f) + delta;
        if (f == Field.ALPHA || f == Field.SOURCE_SIZE || f == Field.TARGET_SIZE || f == Field.PLACEMENT || f == Field.AVOID || f == Field.REVIEW)
            next = Math.max(0, Math.min(n - 1, next));
        choose(f, (next + n) % n);
    }

    private void choose(Field f, int value) {
        if (value == index(f)) return;
        switch (f) {
            case PROVIDER: draft.provider = PROVIDERS[value]; break;
            case MODE: draft.mode = value; break;
            case LANGUAGE: draft.language = value; break;
            case TARGET_COLOR: draft.style.targetColor = value; break;
            case SOURCE_COLOR: draft.style.sourceColor = value; break;
            case TARGET_SIZE: draft.style.targetSize = value; break;
            case SOURCE_SIZE: draft.style.sourceSize = value; break;
            case PLACEMENT: draft.style.placement = value; break;
            case REVIEW: draft.reviewEnabled = value == 1; break;
            case AVOID: draft.style.avoidControls = value == 1; break;
            case ALPHA: draft.style.transparency = value * 10; break;
            default: return;
        }
        draft.changed = true;
        render();
        explain(f);
    }

    private void render() {
        TranslationSettings account = draft.current();
        boolean hasKey = !account.apiKey.isEmpty(), hasModel = !account.model.isEmpty();
        String state = draft.mode == 2 ? "翻译已关闭" : !hasKey ? "待设置密钥" : !hasModel ? "待选择模型" : "已配置";
        status.setText(draft.provider.label + "    ·    " + state);
        status.setTextColor(hasKey && hasModel && draft.mode != 2 ? MINT : SECONDARY);
        for (Field f : SECTIONS[draft.tab]) {
            StudioUi.Row row = rows.get(f);
            if (f == Field.KEY) row.set(hasKey ? "••••••••" : "手机扫码输入", null);
            else if (f == Field.MODEL) row.set(hasModel ? account.model : "获取模型", null);
            else if (f == Field.REVIEW) row.setChecked(draft.reviewEnabled);
            else if (f == Field.AVOID) row.setChecked(draft.style.avoidControls);
            else row.set(choices(f)[index(f)], f == Field.TARGET_COLOR || f == Field.SOURCE_COLOR
                    ? CaptionStyle.COLORS[index(f)] : null);
        }
        preview.update(draft.style, draft.language, MODES[draft.mode], draft.tab == 1);
    }

    private void explain(Field f) {
        String title = f.label;
        String description;
        TranslationSettings c = draft.current();
        switch (f) {
            case PROVIDER:
                title = draft.provider == Provider.GEMINI ? "Google Gemini" : "阿里云百炼  ·  DashScope";
                description = draft.provider == Provider.GEMINI
                        ? "使用 Gemini API 密钥获取可用模型。开启后会发送字幕文本，费用由 Google 计算。"
                        : "请选择与密钥对应的服务地域。北京与新加坡分别保存密钥，开启后会发送字幕文本，可能产生费用。";
                break;
            case KEY:
                title = draft.provider.label + " 的密钥";
                description = "手机扫码粘贴密钥，也可使用遥控器输入。密钥按账号和服务加密保存在这台电视上。";
                break;
            case MODEL:
                title = c.model.isEmpty() ? "选择可用模型" : c.model;
                description = "实时获取模型。左右切换系列，上下选择，移到顶部可搜索或输入自定义型号。";
                break;
            case REVIEW:
                description = "默认只用初翻。开启后，AI 会结合全片英文再次校对译文和分句，可能增加费用。";
                break;
            case MODE:
                description = "双语字幕将译文放在上方，英文原文放在下方。关闭翻译后使用播放器原有的字幕设置。";
                break;
            case LANGUAGE:
                description = "优先翻译人工英文字幕，其次使用自动英文字幕。未提供英文字幕的视频无法翻译。";
                break;
            case TARGET_COLOR: case SOURCE_COLOR:
                title = f.label + "    ·    " + choices(f)[index(f)];
                description = "左右切换颜色，预览会立即更新。明亮画面下建议保留一些深色背景。";
                break;
            case TARGET_SIZE: case SOURCE_SIZE:
                description = "译文和原文的字号可单独调节。默认译文更大，方便在电视上阅读。";
                break;
            case PLACEMENT:
                description = "设置字幕在画面中的固定位置。";
                break;
            case AVOID:
                description = "开启时字幕自动让开播放控件。关闭后，暂停或打开控制栏时字幕保持原位。";
                break;
            default:
                description = "向右让字幕背景更透明。调到 100% 时只保留文字和阴影。";
        }
        if ((f == Field.SOURCE_COLOR || f == Field.SOURCE_SIZE) && draft.mode == 1)
            description = "当前仅显示译文。切换到双语字幕后，可看到英文原文的变化。";
        preview.explain(title, description, choices(f) == null ? OPEN : OPTIONS);
    }

    private void open(Field f) {
        if (f == Field.AVOID || f == Field.REVIEW) {
            choose(f, 1 - index(f));
        } else if (f == Field.KEY) {
            editKey();
        } else if (f == Field.MODEL) {
            if (draft.current().apiKey.isEmpty()) editKey();
            else fetchModels(draft.current());
        } else {
            int[] swatches = f == Field.TARGET_COLOR || f == Field.SOURCE_COLOR ? CaptionStyle.COLORS : null;
            dialogs.choose(f.label, choices(f), index(f), swatches, i -> choose(f, i));
        }
    }

    private void editKey() {
        TranslationSettings original = draft.current();
        phone = new PhoneDialog(ui, dialogs, original, worker, () -> editKey(""),
                original.apiKey.isEmpty() ? () -> {} : () -> clearCredential(original.provider), this::browseModels);
    }

    private void clearCredential(Provider p) {
        dialogs.ask("清除 " + p.label + " 的凭证？",
                "保存后，当前账号在这台电视上的该服务密钥和模型选择会一并清除。其他服务不受影响。",
                "保留", () -> {}, "清除凭证", () -> {
                    draft.profile.put(p, "", "");
                    draft.changed = true;
                    render();
                });
    }

    private void editKey(String initialValue) {
        TranslationSettings before = draft.current();
        dialogs.key(before.provider.label, !before.apiKey.isEmpty(), initialValue,
                key -> fetchModels(before.withKey(key)), () -> clearCredential(before.provider));
    }

    private void browseModels(TranslationSettings candidate, java.util.List<ModelInfo> choices) {
        if (isDestroyed() || isFinishing() || checkOnStart || draft.provider != candidate.provider) return;
        new ModelBrowser(ui, dialogs, candidate, choices, chosen -> {
            draft.profile.put(candidate.provider, candidate.apiKey, chosen);
            draft.changed = true;
            render();
            rows.get(Field.MODEL).view.requestFocus();
            explain(Field.MODEL);
        }, () -> fetchModels(candidate));
    }

    private void fetchModels(TranslationSettings candidate) {
        if (pending != null || saving) return;
        ModelDirectory request = new ModelDirectory();
        pending = request;
        waiting = dialogs.waitFor("正在获取模型", "正在连接 " + candidate.provider.label + "，读取最新可用模型。", this::cancelRequest);
        worker.execute(() -> {
            try {
                candidate.requireCurrent();
                java.util.List<ModelInfo> choices = request.discover(candidate);
                candidate.requireCurrent();
                runOnUiThread(() -> {
                    if (complete(request)) browseModels(candidate, choices);
                });
            } catch (IOException | RuntimeException e) {
                runOnUiThread(() -> {
                    if (!complete(request)) return;
                    if (e instanceof TranslationSettings.AccountChanged) {
                        recreate();
                        return;
                    }
                    String reason = e instanceof IOException && !TextUtils.isEmpty(e.getMessage())
                            ? e.getMessage() : "请检查网络和服务地域。";
                    String draftPrefill = TextUtils.equals(candidate.apiKey, draft.current().apiKey) ? "" : candidate.apiKey;
                    dialogs.ask("获取模型失败", reason, "重试", () -> fetchModels(candidate), "更换密钥", () -> editKey(draftPrefill));
                });
            }
        });
    }

    private boolean complete(ModelDirectory request) {
        if (isFinishing() || isDestroyed() || pending != request) return false;
        pending = null;
        if (waiting != null) waiting.dismiss();
        waiting = null;
        return true;
    }

    private void cancelRequest() {
        ModelDirectory request = pending;
        pending = null;
        if (waiting != null) waiting.dismiss();
        waiting = null;
        if (request != null) request.cancel();
    }

    private void save() {
        if (saving || pending != null || draft == null) return;
        saving = true;
        save.setText("正在保存…");
        Draft current = draft;
        worker.execute(() -> {
            try {
                current.profile.save(this, current.provider, StudioPreview.LANGUAGES[current.language], MODES[current.mode], current.reviewEnabled);
                current.style.save(this, current.profile.accountId);
                runOnUiThread(() -> {
                    if (isFinishing() || isDestroyed()) return;
                    setResult(RESULT_OK);
                    String notice = current.mode != 2 && !current.current().isConfigured()
                            ? "设置已保存，配置密钥和模型后开始翻译" : "字幕设置已保存";
                    Toast.makeText(this, notice, Toast.LENGTH_SHORT).show();
                    finish();
                });
            } catch (IOException | RuntimeException e) {
                runOnUiThread(() -> {
                    if (isFinishing() || isDestroyed()) return;
                    saving = false;
                    save.setText("保存并返回");
                    if (e instanceof TranslationSettings.AccountChanged) {
                        Toast.makeText(this, "账号已切换，已重新加载当前账号的设置", Toast.LENGTH_LONG).show();
                        recreate();
                    } else {
                        String reason = e instanceof IOException && !TextUtils.isEmpty(e.getMessage())
                                ? e.getMessage() : "请检查当前账号后重试。";
                        dialogs.ask("未能保存设置", reason, "返回修改", () -> {}, "重试", this::save);
                    }
                });
            }
        });
    }

    @Override public boolean dispatchKeyEvent(KeyEvent event) {
        if (keyTranslator != null) {
            KeyEvent translated = keyTranslator.translate(event);
            if (translated == null) return true;
            event = translated;
        }
        if (saving) return true;
        if (preview != null) {
            int key = event.getKeyCode();
            boolean toggle = key == KeyEvent.KEYCODE_MEDIA_PLAY_PAUSE || key == KeyEvent.KEYCODE_MEDIA_PLAY
                    || key == KeyEvent.KEYCODE_MEDIA_PAUSE || key == KeyEvent.KEYCODE_MENU;
            if (toggle || preview.isFull()) {
                if (event.getAction() == KeyEvent.ACTION_DOWN && event.getRepeatCount() == 0 &&
                        (toggle || key == KeyEvent.KEYCODE_DPAD_CENTER || key == KeyEvent.KEYCODE_ENTER
                                || key == KeyEvent.KEYCODE_BACK || key == KeyEvent.KEYCODE_ESCAPE))
                    preview.fullScreen(!preview.isFull());
                if (toggle || key == KeyEvent.KEYCODE_BACK || key == KeyEvent.KEYCODE_ESCAPE
                        || key == KeyEvent.KEYCODE_ENTER || key == KeyEvent.KEYCODE_DPAD_CENTER
                        || (key >= KeyEvent.KEYCODE_DPAD_UP && key <= KeyEvent.KEYCODE_DPAD_RIGHT)) return true;
            }
        }
        return super.dispatchKeyEvent(event);
    }

    @Override public void onBackPressed() {
        if (saving) return;
        if (preview != null && preview.isFull()) {
            preview.fullScreen(false);
            return;
        }
        if (draft == null || !draft.changed) {
            finish();
            return;
        }
        dialogs.ask("保存本次修改？", "保存后，当前账号的模型、凭证和字幕样式将在这台电视上生效。",
                "保存并返回", this::save, "放弃修改", this::finish);
    }

    @Override protected void onResume() {
        super.onResume();
        if (keyTranslator != null) keyTranslator.apply();
    }

    @Override protected void onStart() {
        super.onStart();
        if (!checkOnStart) return;
        checkOnStart = false;
        worker.execute(() -> {
            String id;
            try {
                id = TranslationSettings.accountId(this);
            } catch (IOException | RuntimeException unavailable) {
                id = null;
            }
            final String currentId = id;
            runOnUiThread(() -> {
                if (isDestroyed() || isFinishing() || checkOnStart) return;
                if (draft != null && currentId != null && !draft.profile.accountId.equals(currentId)) {
                    recreate();
                }
            });
        });
    }

    @Override protected void onStop() {
        checkOnStart = true;
        if (phone != null) phone.dismiss();
        phone = null;
        super.onStop();
    }

    @Override protected void onDestroy() {
        cancelRequest();
        dialogs.close();
        worker.shutdownNow();
        super.onDestroy();
    }
}
