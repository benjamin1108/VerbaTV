package dev.luma.youtubetv;

import android.app.Activity;
import android.app.AlertDialog;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Typeface;
import android.graphics.drawable.ColorDrawable;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.text.InputType;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.KeyEvent;
import android.view.View;
import android.view.Window;
import android.view.WindowManager;
import android.view.inputmethod.EditorInfo;
import android.widget.AbsListView;
import android.widget.AdapterView;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.GridView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import android.widget.Toast;
import dev.luma.tv.drive.QrCode;
import java.io.IOException;
import java.util.ArrayList;
import java.util.Collections;
import java.util.EnumMap;
import java.util.HashSet;
import java.util.List;
import java.util.Set;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.Future;

import static dev.luma.youtubetv.HomeStyle.*;

public final class MainActivity extends Activity {
    private enum Section { HOME, SUBS, SEARCH }
    private final EnumMap<Section, NavItem> pages = new EnumMap<>(Section.class);
    private final Handler main = new Handler(Looper.getMainLooper());
    private final ExecutorService network = Executors.newFixedThreadPool(3);
    private YouTubeGateway gateway;
    private Section section = Section.HOME;
    private String query = "";
    private String channelId = "", channelName = "";
    private ChannelPicker channelPicker;
    private NavItem account;
    private LinearLayout rail, statePanel;
    private TextView heading, queryButton, message, stateAction, secondaryAction, more;
    private GridView grid;
    private ProgressBar loading;
    private VideoGridAdapter adapter;
    private Future<?> feedCall;
    private int version, restorePosition;
    private AlertDialog loginDialog;
    private Runnable pendingPoll;
    private final List<YouTubeGateway.Video> catalog = new ArrayList<>();
    private String continuation = "";
    private boolean loadingMore;

    @Override protected void onCreate(Bundle saved) {
        super.onCreate(saved);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        getWindow().setFlags(WindowManager.LayoutParams.FLAG_FULLSCREEN, WindowManager.LayoutParams.FLAG_FULLSCREEN);
        gateway = YouTubeGateway.get(this);
        channelPicker = new ChannelPicker(this, gateway.channels, network, (id, name) -> {
            section = Section.SUBS;
            channelId = id;
            channelName = name;
            restorePosition = 0;
            load(true);
            if (!id.isEmpty()) queryButton.requestFocus();
        });
        if (saved != null) {
            section = Section.valueOf(saved.getString("section", Section.HOME.name()));
            query = saved.getString("query", "");
            channelId = saved.getString("channelId", "");
            channelName = saved.getString("channelName", "");
            restorePosition = saved.getInt("position", 0);
        }
        build();
        pages.get(section).view.requestFocus();
        load(true);
    }

    @Override protected void onSaveInstanceState(Bundle out) {
        super.onSaveInstanceState(out);
        out.putString("section", section.name());
        out.putString("query", query);
        out.putString("channelId", channelId);
        out.putString("channelName", channelName);
        out.putInt("position", Math.max(0, grid.getSelectedItemPosition()));
    }

    private void build() {
        LinearLayout page = new LinearLayout(this);
        page.setBackgroundColor(BACK);
        page.setOrientation(LinearLayout.HORIZONTAL);
        setContentView(page);
        rail = new LinearLayout(this);
        rail.setOrientation(LinearLayout.VERTICAL);
        rail.setGravity(Gravity.CENTER_HORIZONTAL);
        rail.setPadding(dp(this, 7), dp(this, 14), dp(this, 7), dp(this, 10));
        page.addView(rail, new LinearLayout.LayoutParams(dp(this, 84), -1));
        pages.put(Section.HOME, nav("首页", Symbol.HOME, () -> select(Section.HOME)));
        pages.put(Section.SUBS, nav("订阅", Symbol.SUBS, () -> select(Section.SUBS)));
        pages.put(Section.SEARCH, nav("搜索", Symbol.SEARCH, () -> select(Section.SEARCH)));
        rail.addView(new View(this), new LinearLayout.LayoutParams(1, 0, 1f));
        nav("字幕设置", Symbol.OPTIONS, () -> startActivity(new Intent(this, SettingsActivity.class)));
        account = nav("登录", Symbol.ACCOUNT, this::accountAction);

        LinearLayout body = new LinearLayout(this);
        body.setOrientation(LinearLayout.VERTICAL);
        body.setPadding(dp(this, 12), dp(this, 18), dp(this, 30), 0);
        page.addView(body, new LinearLayout.LayoutParams(0, -1, 1f));
        LinearLayout header = new LinearLayout(this);
        header.setGravity(Gravity.CENTER_VERTICAL);
        body.addView(header, new LinearLayout.LayoutParams(-1, dp(this, 42)));
        heading = text(this, "", 28, WHITE, true);
        header.addView(heading, new LinearLayout.LayoutParams(0, -2, 1f));
        Icon brand = new Icon(this, Symbol.YOUTUBE);
        header.addView(brand, new LinearLayout.LayoutParams(dp(this, 31), dp(this, 27)));
        TextView wordmark = text(this, "YouTube", 21, WHITE, true);
        wordmark.setTypeface(Typeface.create("sans-serif-condensed", Typeface.BOLD));
        wordmark.setPadding(dp(this, 3), 0, 0, 0);
        header.addView(wordmark);
        queryButton = pill("搜索视频", () -> {
            if (section == Section.SEARCH) searchDialog();
            else channelPicker.show();
        });
        LinearLayout.LayoutParams searchParams = new LinearLayout.LayoutParams(-2, dp(this, 38));
        searchParams.topMargin = dp(this, 5);
        body.addView(queryButton, searchParams);
        FrameLayout content = new FrameLayout(this);
        content.setPadding(0, dp(this, 8), 0, 0);
        body.addView(content, new LinearLayout.LayoutParams(-1, 0, 1f));

        grid = new GridView(this);
        grid.setFocusableInTouchMode(true);
        grid.setNumColumns(Math.max(2, Math.min(5, (getResources().getConfiguration().screenWidthDp - 126) / 205)));
        grid.setHorizontalSpacing(dp(this, 11));
        grid.setVerticalSpacing(dp(this, 15));
        grid.setPadding(0, dp(this, 4), 0, dp(this, 20));
        grid.setClipToPadding(false);
        grid.setStretchMode(GridView.STRETCH_COLUMN_WIDTH);
        grid.setVerticalScrollBarEnabled(false);
        grid.setSelector(new ColorDrawable(Color.TRANSPARENT));
        grid.setDescendantFocusability(GridView.FOCUS_BLOCK_DESCENDANTS);
        adapter = new VideoGridAdapter(grid);
        grid.setAdapter(adapter);
        grid.setOnItemClickListener((p, v, pos, id) -> play(adapter.getItem(pos)));
        grid.setOnItemSelectedListener(new AdapterView.OnItemSelectedListener() {
            @Override public void onItemSelected(AdapterView<?> parent, View item, int position, long id) {
                adapter.updateFocus();
            }
            @Override public void onNothingSelected(AdapterView<?> parent) { adapter.updateFocus(); }
        });
        grid.setOnScrollListener(new AbsListView.OnScrollListener() {
            @Override public void onScroll(AbsListView v, int first, int visible, int total) { adapter.updateFocus(); }
            @Override public void onScrollStateChanged(AbsListView v, int state) { }
        });
        grid.setOnFocusChangeListener((v, focused) -> grid.post(adapter::updateFocus));
        grid.setOnKeyListener((v, key, event) -> {
            if (event.getAction() == KeyEvent.ACTION_DOWN && key == KeyEvent.KEYCODE_DPAD_LEFT
                    && grid.getSelectedItemPosition() % Math.max(1, grid.getNumColumns()) == 0) {
                return pages.get(section).view.requestFocus();
            }
            if (event.getAction() == KeyEvent.ACTION_DOWN && key == KeyEvent.KEYCODE_DPAD_DOWN
                    && more.getVisibility() == View.VISIBLE
                    && grid.getSelectedItemPosition() + grid.getNumColumns() >= adapter.getCount()) {
                return more.requestFocus();
            }
            return false;
        });
        content.addView(grid);
        statePanel = new LinearLayout(this);
        statePanel.setPadding(dp(this, 18), 0, dp(this, 18), 0);
        statePanel.setGravity(Gravity.CENTER);
        statePanel.setOrientation(LinearLayout.VERTICAL);
        content.addView(statePanel);
        loading = new ProgressBar(this);
        statePanel.addView(loading, new LinearLayout.LayoutParams(dp(this, 32), dp(this, 32)));
        message = text(this, "", 18, WHITE, false);
        message.setGravity(Gravity.CENTER);
        message.setAccessibilityLiveRegion(View.ACCESSIBILITY_LIVE_REGION_POLITE);
        statePanel.addView(message);
        LinearLayout actions = new LinearLayout(this);
        actions.setGravity(Gravity.CENTER);
        statePanel.addView(actions);
        stateAction = pill("", () -> {});
        secondaryAction = pill("", () -> {});
        LinearLayout.LayoutParams button = new LinearLayout.LayoutParams(-2, dp(this, 42));
        button.topMargin = dp(this, 13);
        actions.addView(stateAction, button);
        LinearLayout.LayoutParams secondary = new LinearLayout.LayoutParams(button);
        secondary.leftMargin = dp(this, 8);
        actions.addView(secondaryAction, secondary);
        more = pill("加载更多", this::loadMore);
        LinearLayout.LayoutParams bottom = new LinearLayout.LayoutParams(-2, dp(this, 38));
        bottom.gravity = Gravity.CENTER_HORIZONTAL;
        bottom.topMargin = dp(this, 3);
        bottom.bottomMargin = dp(this, 7);
        body.addView(more, bottom);
        more.setVisibility(View.GONE);
    }

    private final class NavItem {
        final LinearLayout view;
        final Icon icon;
        final TextView label;
        boolean active;

        NavItem(LinearLayout view, Icon icon, TextView label) {
            this.view = view;
            this.icon = icon;
            this.label = label;
        }

        void style() {
            boolean focus = view.isFocused();
            view.setBackground(shape(MainActivity.this, focus ? WHITE : active ? TILE : BACK, 14));
            icon.tint(focus ? BACK : WHITE);
            label.setTextColor(focus ? BACK : WHITE);
        }
    }

    private NavItem nav(String name, Symbol symbol, Runnable onClick) {
        LinearLayout row = new LinearLayout(this);
        row.setOrientation(LinearLayout.VERTICAL);
        row.setGravity(Gravity.CENTER);
        row.setFocusable(true);
        row.setContentDescription(name);
        Icon icon = new Icon(this, symbol);
        row.addView(icon, new LinearLayout.LayoutParams(dp(this, 22), dp(this, 22)));
        TextView label = text(this, name, 12, WHITE, false);
        label.setGravity(Gravity.CENTER);
        label.setPadding(0, dp(this, 3), 0, 0);
        row.addView(label);
        NavItem nav = new NavItem(row, icon, label);
        nav.style();
        row.setOnFocusChangeListener((v, focus) -> nav.style());
        row.setOnClickListener(v -> onClick.run());
        row.setOnKeyListener((v, key, event) -> {
            if (key == KeyEvent.KEYCODE_DPAD_RIGHT && event.getAction() == KeyEvent.ACTION_DOWN) {
                if (grid.getVisibility() == View.VISIBLE) return grid.requestFocus();
                if (queryButton.getVisibility() == View.VISIBLE) return queryButton.requestFocus();
                if (stateAction.getVisibility() == View.VISIBLE) return stateAction.requestFocus();
            }
            return false;
        });
        LinearLayout.LayoutParams params = new LinearLayout.LayoutParams(-1, dp(this, 52));
        params.bottomMargin = dp(this, 3);
        rail.addView(row, params);
        return nav;
    }

    private TextView pill(String name, Runnable action) {
        TextView button = text(this, name, 16, WHITE, true);
        button.setGravity(Gravity.CENTER);
        button.setPadding(dp(this, 20), 0, dp(this, 20), 0);
        button.setSingleLine(true);
        button.setEllipsize(TextUtils.TruncateAt.END);
        button.setFocusable(true);
        button.setOnClickListener(v -> action.run());
        button.setBackground(shape(this, TILE, 25));
        button.setOnFocusChangeListener((v, focus) -> {
            button.setBackground(shape(this, focus ? WHITE : TILE, 25));
            button.setTextColor(focus ? BACK : WHITE);
        });
        return button;
    }

    private void select(Section next) {
        restorePosition = 0;
        section = next;
        load(true);
        if (section == Section.SEARCH && query.isEmpty()) searchDialog();
    }

    private void load(boolean focusResults) {
        int generation = ++version;
        if (feedCall != null) feedCall.cancel(true);
        catalog.clear();
        continuation = "";
        loadingMore = false;
        more.setEnabled(true);
        more.setText("加载更多");
        more.setVisibility(View.GONE);
        for (Section item : Section.values()) {
            NavItem nav = pages.get(item);
            nav.active = section == item;
            nav.style();
        }
        updateAccount();
        boolean signedIn = gateway.signedIn();
        if (!signedIn) { channelId = ""; channelName = ""; }
        heading.setText(section == Section.HOME ? "首页" : section == Section.SUBS
                ? (channelId.isEmpty() ? "订阅内容" : channelName) : "搜索");
        queryButton.setVisibility(section == Section.SEARCH || signedIn ? View.VISIBLE : View.GONE);
        queryButton.setText(section == Section.SEARCH ? (query.isEmpty() ? "输入关键词" : "搜索　" + query) : "我的订阅频道");
        if (section == Section.SEARCH && query.isEmpty()) {
            showState("输入片名、频道名或关键词搜索 YouTube。", "", null);
            return;
        }
        if (section == Section.SUBS && !signedIn) {
            if (gateway.hasOAuthClient()) showState("登录 YouTube 后即可查看订阅频道的最新视频。", "登录", this::beginLogin);
            else guestState();
            return;
        }
        final Section requested = section;
        final String searchTerm = section == Section.SUBS ? channelId : query;
        showState("", "", null);
        feedCall = network.submit(() -> {
            try {
                YouTubeGateway.Page result = page(requested, searchTerm, "");
                main.post(() -> {
                    if (generation != version || isDestroyed()) return;
                    catalog.addAll(result.videos);
                    continuation = result.continuation == null ? "" : result.continuation;
                    updatePageHeading(result);
                    if (catalog.isEmpty()) {
                        showEmptyPage(result);
                        return;
                    }
                    boolean moveFocus = focusResults && (getCurrentFocus() == null
                            || pages.get(section).view.isFocused() || queryButton.isFocused());
                    statePanel.setVisibility(View.GONE);
                    grid.setVisibility(View.VISIBLE);
                    adapter.show(catalog);
                    more.setVisibility(continuation.isEmpty() ? View.GONE : View.VISIBLE);
                    int position = Math.min(restorePosition, catalog.size() - 1);
                    grid.setSelection(position);
                    if (moveFocus) grid.requestFocus();
                    grid.post(adapter::updateFocus);
                });
            } catch (IOException e) {
                main.post(() -> {
                    if (generation != version || isDestroyed()) return;
                    if (signedIn && !gateway.signedIn()) {
                        updateAccount();
                        if (requested != Section.SEARCH) queryButton.setVisibility(View.GONE);
                        showState("Google 账号授权已失效。", "登录", this::beginLogin);
                        return;
                    }
                    showState(problem(e, "无法载入视频，请检查网络后重试。"), "重试", () -> load(true));
                });
            }
        });
    }

    private YouTubeGateway.Page page(Section requested, String term, String cursor) throws IOException {
        if (requested == Section.SUBS && !term.isEmpty()) {
            return gateway.channels.uploads(gateway.channels.uploadPlaylist(term), cursor);
        }
        return requested == Section.SEARCH ? gateway.searchPage(term, cursor)
                : gateway.feedPage(requested == Section.SUBS, cursor);
    }

    private void updatePageHeading(YouTubeGateway.Page result) {
        if (result.subscriptionUploads) heading.setText("来自订阅频道");
        else if (section == Section.HOME && !result.videos.isEmpty()) heading.setText("为你推荐");
    }

    private void showEmptyPage(YouTubeGateway.Page result) {
        if (!continuation.isEmpty()) {
            showState("这一页暂无公开视频。", "查看下一页", this::loadMore);
        } else if (section == Section.SEARCH) {
            showState("没有找到相关视频。", "更换关键词", this::searchDialog);
        } else if (section == Section.HOME && !gateway.hasOAuthClient()) {
            guestState();
        } else if (section == Section.HOME && !gateway.signedIn()) {
            showState("搜索公开视频，或登录查看你的订阅。", "搜索视频", () -> select(Section.SEARCH));
            secondaryAction.setVisibility(View.VISIBLE);
            secondaryAction.setText("登录");
            secondaryAction.setOnClickListener(v -> beginLogin());
        } else {
            String reason = result.subscriptionUploads || section == Section.SUBS
                    ? "暂无可显示的订阅视频。" : "暂无推荐视频。";
            showState(reason, "搜索视频", () -> select(Section.SEARCH));
        }
    }

    private void loadMore() {
        if (loadingMore || continuation.isEmpty()) return;
        loadingMore = true;
        final int generation = version;
        final Section requested = section;
        final String term = requested == Section.SUBS ? channelId : query;
        final String cursor = continuation;
        more.setText("正在载入…");
        if (catalog.isEmpty()) stateAction.setText("正在载入…");
        feedCall = network.submit(() -> {
            try {
                YouTubeGateway.Page result = page(requested, term, cursor);
                main.post(() -> {
                    if (generation != version || isDestroyed()) return;
                    int firstNew = catalog.size();
                    Set<String> ids = new HashSet<>();
                    for (YouTubeGateway.Video v : catalog) ids.add(v.id);
                    for (YouTubeGateway.Video v : result.videos) if (ids.add(v.id)) catalog.add(v);
                    String next = result.continuation;
                    continuation = next == null || cursor.equals(next) ? "" : next;
                    boolean moveFocus = more.hasFocus() || stateAction.hasFocus();
                    loadingMore = false;
                    updatePageHeading(result);
                    if (catalog.isEmpty()) {
                        showEmptyPage(result);
                        return;
                    }
                    if (firstNew == 0) {
                        statePanel.setVisibility(View.GONE);
                        grid.setVisibility(View.VISIBLE);
                        adapter.show(catalog);
                    } else adapter.notifyDataSetChanged();
                    more.setVisibility(continuation.isEmpty() ? View.GONE : View.VISIBLE);
                    more.setText("加载更多");
                    if (moveFocus && (firstNew < catalog.size() || continuation.isEmpty())) {
                        grid.requestFocus();
                        grid.setSelection(Math.min(firstNew, catalog.size() - 1));
                    }
                });
            } catch (IOException e) {
                main.post(() -> {
                    if (generation != version || isDestroyed()) return;
                    loadingMore = false;
                    more.setText("重试加载更多");
                    if (catalog.isEmpty()) stateAction.setText("重试加载");
                    Toast.makeText(this, problem(e, "无法加载更多视频。"), Toast.LENGTH_LONG).show();
                });
            }
        });
    }

    private void showState(String text, String action, Runnable click) {
        grid.setVisibility(View.GONE);
        adapter.show(Collections.emptyList());
        statePanel.setVisibility(View.VISIBLE);
        loading.setVisibility(text.isEmpty() ? View.VISIBLE : View.GONE);
        message.setText(text);
        message.setVisibility(text.isEmpty() ? View.GONE : View.VISIBLE);
        stateAction.setText(action);
        stateAction.setVisibility(click != null ? View.VISIBLE : View.GONE);
        stateAction.setOnClickListener(click == null ? null : v -> click.run());
        secondaryAction.setVisibility(View.GONE);
    }

    private void guestState() {
        showState(GoogleTvAuth.UNAVAILABLE, "搜索视频", () -> select(Section.SEARCH));
    }

    private void play(YouTubeGateway.Video video) {
        Intent player = new Intent(this, PlayerActivity.class);
        player.putExtra("videoId", video.id);
        player.putExtra("title", video.title);
        startActivity(player);
    }

    private void searchDialog() {
        AlertDialog.Builder builder = dialog();
        EditText field = new EditText(builder.getContext());
        field.setSingleLine(true);
        field.setInputType(InputType.TYPE_CLASS_TEXT);
        field.setImeOptions(EditorInfo.IME_ACTION_SEARCH);
        field.setHint("视频或频道");
        field.setText(query);
        field.selectAll();
        FrameLayout container = new FrameLayout(builder.getContext());
        container.setPadding(dp(this, 24), dp(this, 6), dp(this, 24), 0);
        container.addView(field);
        AlertDialog search = builder.setTitle("搜索 YouTube").setView(container)
                .setNegativeButton("取消", null)
                .setPositiveButton("搜索", (d, which) -> {
                    query = field.getText().toString().trim();
                    restorePosition = 0;
                    load(true);
                }).create();
        field.setOnEditorActionListener((v, action, event) -> {
            if (action != EditorInfo.IME_ACTION_SEARCH) return false;
            search.getButton(AlertDialog.BUTTON_POSITIVE).performClick();
            return true;
        });
        field.requestFocus();
        search.getWindow().setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_VISIBLE);
        search.show();
    }

    private void updateAccount() {
        account.view.setVisibility(gateway.hasOAuthClient() ? View.VISIBLE : View.GONE);
        String label = gateway.signedIn() ? "已登录" : "登录";
        account.label.setText(label);
        account.view.setContentDescription(gateway.signedIn() ? "账户，退出登录" : label);
    }

    private void accountAction() {
        if (!gateway.signedIn()) {
            beginLogin();
            return;
        }
        dialog().setTitle("退出 YouTube 账号？").setNegativeButton("取消", null)
                .setPositiveButton("退出登录", (d, which) -> {
                    network.submit(() -> {
                        try {
                            gateway.signOut();
                            main.post(() -> { if (!isDestroyed()) load(true); });
                        } catch (IOException e) {
                            main.post(() -> {
                                if (!isDestroyed()) Toast.makeText(this, problem(e, "退出登录失败。"), Toast.LENGTH_LONG).show();
                            });
                        }
                    });
                }).show();
    }

    private void beginLogin() {
        if (loginDialog != null || !gateway.hasOAuthClient()) return;
        if (pendingPoll != null) main.removeCallbacks(pendingPoll);
        LinearLayout details = new LinearLayout(this);
        details.setGravity(Gravity.CENTER_VERTICAL);
        details.setPadding(dp(this, 24), dp(this, 12), dp(this, 24), dp(this, 4));
        ImageView qr = new ImageView(this);
        qr.setContentDescription("Google 登录网址二维码");
        qr.setVisibility(View.GONE);
        LinearLayout.LayoutParams qrSize = new LinearLayout.LayoutParams(dp(this, 100), dp(this, 100));
        qrSize.rightMargin = dp(this, 16);
        details.addView(qr, qrSize);
        LinearLayout words = new LinearLayout(this);
        words.setOrientation(LinearLayout.VERTICAL);
        details.addView(words, new LinearLayout.LayoutParams(0, -2, 1f));
        TextView instructions = text(this, "正在获取登录码…", 16, WHITE, false);
        TextView code = text(this, "", 32, WHITE, true);
        code.setLetterSpacing(.12f);
        code.setPadding(0, dp(this, 8), 0, 0);
        words.addView(instructions);
        words.addView(code);
        AlertDialog current = dialog().setTitle("登录 YouTube").setView(details)
                .setNegativeButton("取消", null).create();
        loginDialog = current;
        current.setOnDismissListener(d -> {
            if (loginDialog != current) return;
            if (pendingPoll != null) main.removeCallbacks(pendingPoll);
            gateway.cancelLogin();
            pendingPoll = null;
            loginDialog = null;
        });
        current.show();
        network.submit(() -> {
            try {
                YouTubeGateway.Login login = gateway.beginLogin();
                main.post(() -> {
                    if (!isLoginOpen(current)) return;
                    instructions.setText("在手机或电脑上打开 " + login.url + "，然后输入下方登录码。");
                    code.setText(login.code);
                    try {
                        qr.setImageBitmap(QrCode.render(login.url, dp(this, 180)));
                        qr.setVisibility(View.VISIBLE);
                    } catch (IllegalArgumentException ignored) {
                        // Longer verification URLs remain available as text.
                    }
                    long expires = SystemClock.elapsedRealtime() + login.expiresInSeconds * 1000L;
                    poll(current, login, expires);
                });
            } catch (IOException e) { main.post(() -> loginError(current, e)); }
        });
    }

    private boolean isLoginOpen(AlertDialog current) {
        return loginDialog == current && current.isShowing() && !isDestroyed();
    }

    private void poll(AlertDialog current, YouTubeGateway.Login login, long expires) {
        pendingPoll = () -> {
            if (!isLoginOpen(current)) return;
            if (SystemClock.elapsedRealtime() >= expires) {
                loginError(current, new IOException("登录码已过期，请重新获取。"));
                return;
            }
            network.submit(() -> {
                try {
                    boolean complete = gateway.pollLogin(login);
                    main.post(() -> {
                        if (isDestroyed()) return;
                        if (complete) {
                            if (isLoginOpen(current)) current.dismiss();
                            load(true);
                        } else if (isLoginOpen(current)) {
                            poll(current, login, expires);
                        }
                    });
                } catch (IOException e) { main.post(() -> loginError(current, e)); }
            });
        };
        main.postDelayed(pendingPoll, Math.max(1, login.intervalSeconds) * 1000L);
    }

    private void loginError(AlertDialog current, IOException e) {
        if (!isLoginOpen(current)) return;
        current.dismiss();
        dialog().setTitle("无法登录").setMessage(problem(e, "请检查网络后重试。"))
                .setNegativeButton("关闭", null)
                .setPositiveButton("重试", (d, which) -> beginLogin()).show();
    }

    private String problem(IOException e, String fallback) {
        return TextUtils.isEmpty(e.getMessage()) ? fallback : e.getMessage();
    }

    private AlertDialog.Builder dialog() {
        return new AlertDialog.Builder(this, android.R.style.Theme_Material_Dialog_Alert);
    }

    @Override public void onBackPressed() {
        if (grid.hasFocus() || queryButton.hasFocus() || statePanel.hasFocus() || more.hasFocus()) pages.get(section).view.requestFocus();
        else if (section == Section.SUBS && !channelId.isEmpty()) {
            channelId = "";
            channelName = "";
            select(Section.SUBS);
        }
        else if (section != Section.HOME) select(Section.HOME);
        else super.onBackPressed();
    }

    @Override protected void onDestroy() {
        ++version;
        channelPicker.dismiss();
        main.removeCallbacksAndMessages(null);
        if (loginDialog != null) loginDialog.dismiss();
        network.shutdownNow();
        adapter.close();
        super.onDestroy();
    }
}
