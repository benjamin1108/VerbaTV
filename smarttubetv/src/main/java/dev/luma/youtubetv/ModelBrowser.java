package dev.luma.youtubetv;

import android.graphics.Typeface;
import android.text.InputFilter;
import android.text.InputType;
import android.text.TextUtils;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.TextView;
import java.util.ArrayList;
import java.util.List;
import static dev.luma.youtubetv.StudioUi.*;

/** A fixed-size TV viewport. Only five rows are inflated, even for very large catalogs. */
final class ModelBrowser {
    interface Select { void model(String id); }
    private final StudioUi ui;
    private final StudioDialogs dialogs;
    private final StudioDialogs.Sheet sheet;
    private final TranslationSettings settings;
    private final List<ModelInfo> all;
    private final List<String> groups = new ArrayList<>();
    private final Select select;
    private final FrameLayout list;
    private final TextView group, search, empty, count, title, family, source, code, details;
    private final TextView[] names = new TextView[5], ids = new TextView[5], badges = new TextView[5];
    private final FrameLayout[] rows = new FrameLayout[5];
    private int index, category;
    private String query = "";
    private List<ModelInfo> visible;

    ModelBrowser(StudioUi ui, StudioDialogs dialogs, TranslationSettings settings, List<ModelInfo> models,
                 Select select, Runnable reload) {
        this.ui = ui;
        this.dialogs = dialogs;
        this.settings = settings;
        this.all = models;
        this.select = select;
        groups.add(ModelInfo.ALL);
        if (!ModelInfo.filter(all, ModelInfo.PICKS, "").isEmpty()) groups.add(ModelInfo.PICKS);
        for (String feature : new String[]{ModelInfo.STRUCTURED,ModelInfo.THINKING,ModelInfo.MULTI})
            if (!ModelInfo.filter(all, feature, "").isEmpty()) groups.add(feature);
        for (ModelInfo info : models) if (!groups.contains(info.family)) groups.add(info.family);
        if (settings.model.isEmpty() && groups.contains(ModelInfo.PICKS)) category = 1;
        sheet = dialogs.new Sheet("选择翻译模型    ·    " + settings.provider.label, "", 866);
        FrameLayout body = new FrameLayout(ui.activity);
        sheet.add(body, 376, 12);
        group = ui.button("", false, () -> nextGroup(1));
        search = ui.button("搜索名称或型号", false, () -> input(false));
        TextView refresh = ui.button("刷新列表", false, () -> { sheet.dialog.dismiss(); reload.run(); });
        TextView custom = ui.button("自定义型号", false, () -> input(true));
        ui.place(body,group,0,0,218,41);
        ui.place(body,search,229,0,252,41);
        ui.place(body,refresh,492,0,153,41);
        ui.place(body,custom,656,0,164,41);
        list = new FrameLayout(ui.activity);
        list.setFocusable(true);
        list.setId(View.generateViewId());
        list.setOnKeyListener((v,k,e) -> listKey(k,e));
        list.setOnFocusChangeListener((v,on) -> draw());
        list.setOnClickListener(v -> choose());
        ui.place(body,list,0,56,481,285);
        for (TextView action : new TextView[]{group,search,refresh,custom}) {
            action.setId(View.generateViewId());
            action.setNextFocusDownId(list.getId());
        }
        for (int i = 0; i < rows.length; i++) {
            int row = i;
            FrameLayout item = rows[i] = new FrameLayout(ui.activity);
            ui.place(list,item,0,57*i,481,53);
            names[i] = text(item,"",16,WHITE,14,3,359,26);
            names[i].setTypeface(MEDIUM);
            ids[i] = text(item,"",12,QUIET,14,28,450,20);
            badges[i] = text(item,"",12,MINT,375,5,92,24);
            badges[i].setGravity(Gravity.END | Gravity.CENTER_VERTICAL);
            item.setOnClickListener(v -> { index = first() + row; choose(); });
        }
        empty = ui.text("没有匹配的模型\n按上键修改搜索，或按左右键切换分组",16,SECONDARY);
        empty.setGravity(Gravity.CENTER);
        ui.place(list,empty,0,0,481,280);
        FrameLayout detail = new FrameLayout(ui.activity);
        detail.setBackground(ui.tile(0xFF0A1522,14,EDGE));
        ui.place(body,detail,496,56,324,281);
        family = text(detail,"",13,MINT,17,12,290,22);
        title = text(detail,"",19,WHITE,17,39,290,28);
        title.setTypeface(MEDIUM);
        source = text(detail,"",13,SECONDARY,17,70,290,21);
        code = text(detail,"",12,QUIET,17,92,290,21);
        code.setTypeface(Typeface.MONOSPACE);
        code.setEllipsize(TextUtils.TruncateAt.MIDDLE);
        details = ui.text("",14,SECONDARY);
        details.setLineSpacing(ui.dp(4),1);
        details.setGravity(Gravity.TOP);
        ui.place(detail,details,17,125,290,150);
        count = text(body,"",13,QUIET,0,349,820,24);
        filter();
        for (int i = 0; i < visible.size(); i++) if (settings.model.equals(visible.get(i).id)) index = i;
        draw();
        sheet.show(list);
    }

    private TextView text(FrameLayout p, String s, int size, int color, int x, int y, int w, int h) {
        TextView view = ui.line(s,size,color);
        view.setGravity(Gravity.CENTER_VERTICAL);
        ui.place(p,view,x,y,w,h);
        return view;
    }

    private void filter() {
        visible = ModelInfo.filter(all, groups.get(category), query);
        index = 0;
        draw();
    }

    private int first() { return ModelWindow.first(index, visible.size(), rows.length); }

    private void draw() {
        if (visible == null) return;
        group.setText("‹    " + groups.get(category) + "  ·  " + visible.size() + "    ›");
        search.setText(query.isEmpty() ? "搜索名称或型号" : "搜索    " + query);
        empty.setVisibility(visible.isEmpty() ? View.VISIBLE : View.GONE);
        for (int i = 0; i < rows.length; i++) {
            int position = first() + i;
            if (position >= visible.size()) { rows[i].setVisibility(View.GONE); continue; }
            ModelInfo item = visible.get(position);
            rows[i].setVisibility(View.VISIBLE);
            boolean active = position == index;
            boolean focus = active && list.hasFocus();
            rows[i].setBackground(ui.tile(focus ? MINT : active ? 0xFF214248 : 0xFF152336,10,0));
            names[i].setText(item.title);
            names[i].setTextColor(focus ? INK : WHITE);
            ids[i].setText(item.id);
            ids[i].setTextColor(focus ? 0xFF214650 : QUIET);
            boolean current = item.id.equals(settings.model);
            badges[i].setText(current ? "已选择" : item.recommended ? "字幕建议" : item.purpose);
            badges[i].setTextColor(focus ? INK : current || item.recommended ? MINT : SECONDARY);
        }
        count.setText((visible.isEmpty() ? 0 : index + 1) + " / " + visible.size()
                + "        上下选择    ·    左右换组    ·    频道键翻页    ·    确认使用    ·    返回取消");
        ModelInfo item = visible.isEmpty() ? null : visible.get(index);
        family.setText(item == null ? "搜索提示" : item.family + "   /   " + item.purpose);
        source.setText(item == null ? "" : item.source);
        title.setText(item == null ? "试试其他关键词" : item.title);
        code.setText(item == null ? "" : item.id);
        details.setText(item == null ? "可按名称、系列或型号搜索。\n清空搜索可恢复全部结果。" : item.details);
        list.setContentDescription(item == null ? "无匹配模型" : item.title + "，" + item.id + "，" + item.purpose);
    }

    private void choose() {
        if (visible.isEmpty()) { search.requestFocus(); return; }
        done(visible.get(index).id);
    }

    private void done(String id) {
        sheet.dialog.dismiss();
        select.model(id);
    }

    private void nextGroup(int delta) {
        category = (category + groups.size() + delta) % groups.size();
        filter();
    }

    private boolean listKey(int key, KeyEvent e) {
        boolean press = e.getAction() == KeyEvent.ACTION_DOWN;
        switch (key) {
            case KeyEvent.KEYCODE_DPAD_LEFT: case KeyEvent.KEYCODE_DPAD_RIGHT:
                if (press) nextGroup(key == KeyEvent.KEYCODE_DPAD_LEFT ? -1 : 1);
                return true;
            case KeyEvent.KEYCODE_DPAD_UP: case KeyEvent.KEYCODE_DPAD_DOWN:
            case KeyEvent.KEYCODE_CHANNEL_UP: case KeyEvent.KEYCODE_CHANNEL_DOWN:
            case KeyEvent.KEYCODE_PAGE_UP: case KeyEvent.KEYCODE_PAGE_DOWN:
                if (press) {
                    if (key == KeyEvent.KEYCODE_DPAD_UP && index == 0) { search.requestFocus(); return true; }
                    int delta = key == KeyEvent.KEYCODE_DPAD_UP ? -1 : key == KeyEvent.KEYCODE_DPAD_DOWN ? 1
                            : key == KeyEvent.KEYCODE_CHANNEL_UP || key == KeyEvent.KEYCODE_PAGE_UP ? -rows.length : rows.length;
                    index = Math.max(0, Math.min(visible.size()-1, index + delta));
                    draw();
                }
                return true;
            default: return false;
        }
    }

    private void input(boolean custom) {
        StudioDialogs.Sheet prompt = dialogs.new Sheet(custom ? "自定义型号" : "搜索模型",
                custom ? "仅填写当前服务商的模型 ID。此型号不会经过目录验证，请确认支持字幕所需的文本和 JSON 输出。"
                        : "搜索所有分组，可组合输入系列、名称或型号。清空后显示全部。", 560);
        EditText field = new EditText(ui.activity);
        field.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS);
        field.setSingleLine();
        field.setSaveEnabled(false);
        field.setHint(custom ? "模型 ID" : "输入关键词");
        field.setHintTextColor(QUIET);
        field.setTextColor(WHITE);
        field.setTextSize(TypedValue.COMPLEX_UNIT_PX,ui.dp(16));
        field.setFilters(new InputFilter[]{new InputFilter.LengthFilter(custom ? 256 : 96)});
        field.setImeOptions((custom ? EditorInfo.IME_ACTION_DONE : EditorInfo.IME_ACTION_SEARCH)
                | EditorInfo.IME_FLAG_NO_EXTRACT_UI | EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING);
        field.setText(custom ? settings.model : query);
        field.selectAll();
        prompt.add(field,48,10);
        Runnable apply = () -> {
            String value = field.getText().toString().trim();
            if (custom && !ModelInfo.custom(value,settings.provider)) {
                prompt.subtitle.setText("请输入有效的模型 ID，不能包含网址或空格。");
                prompt.subtitle.setTextColor(ALERT);
                field.requestFocus();
                return;
            }
            prompt.dialog.dismiss();
            if (custom) { done(value); return; }
            query = value;
            category = 0;
            filter();
            list.requestFocus();
        };
        TextView ok = prompt.actions(custom ? "使用此型号" : "搜索", () -> {}, "取消", () -> {});
        ok.setOnClickListener(v -> apply.run());
        field.setOnEditorActionListener((v,action,e) -> {
            if (action != EditorInfo.IME_ACTION_SEARCH && action != EditorInfo.IME_ACTION_DONE) return false;
            apply.run();
            return true;
        });
        prompt.dialog.getWindow().clearFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN);
        prompt.dialog.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE
                | WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE);
        prompt.showNested(field);
    }
}
