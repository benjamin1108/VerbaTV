package dev.luma.verba.updates;

import android.app.Activity;
import android.content.ClipData;
import android.content.Intent;
import android.content.pm.PackageInfo;
import android.content.pm.PackageManager;
import android.content.pm.Signature;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.view.Window;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.TextView;
import androidx.core.content.FileProvider;

import java.io.File;
import java.io.IOException;
import java.util.concurrent.Future;

public final class UpdateActivity extends Activity {
    private static final int SOURCES = 102;
    private TextView title, message, primary, cancel;
    private ProgressBar bar;
    private ReleaseInfo update;
    private Future<?> task;
    private boolean foreground;
    private File ready;

    @Override protected void onCreate(Bundle state) {
        super.onCreate(state);
        requestWindowFeature(Window.FEATURE_NO_TITLE);
        LinearLayout panel = new LinearLayout(this);
        panel.setOrientation(LinearLayout.VERTICAL);
        panel.setBackground(tile(0xff0c1723, 18));
        panel.setPadding(dp(28), dp(25), dp(28), dp(23));
        TextView logo = label("Verba TV", 17, 0xff5de8d0);
        panel.addView(logo);
        title = label("", 25, 0xfff4fbff);
        title.setPadding(0, dp(10), 0, dp(8));
        panel.addView(title);
        message = label("", 16, 0xffc5d4e1);
        message.setLineSpacing(dp(4), 1f);
        panel.addView(message);
        bar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        bar.setMax(100);
        bar.setProgressTintList(android.content.res.ColorStateList.valueOf(0xff5de8d0));
        panel.addView(bar, -1, dp(25));
        LinearLayout buttons = new LinearLayout(this);
        buttons.setGravity(Gravity.END);
        buttons.setPadding(0, dp(21), 0, 0);
        primary = button("下载更新");
        cancel = button("返回");
        cancel.setOnClickListener(v -> finish());
        buttons.addView(primary, dp(168), dp(47));
        buttons.addView(new View(this), dp(14), 1);
        buttons.addView(cancel, dp(108), dp(47));
        panel.addView(buttons);
        setContentView(panel);
        Window w = getWindow();
        w.setBackgroundDrawableResource(android.R.color.transparent);
        w.setDimAmount(.63f);
        w.setLayout(Math.min(dp(500), getResources().getDisplayMetrics().widthPixels - dp(54)), -2);
        String data = getIntent().getStringExtra("metadata");
        if (data != null) {
            try { offer(ReleaseInfo.parse(data, VerbaUpdates.arm64())); return; }
            catch (IOException ignored) { }
        }
        refresh();
    }

    private void refresh() {
        panel("正在检查更新", "正在连接 GitHub Releases…", null, null);
        task = VerbaUpdates.WORKER.submit(() -> {
            try {
                String data = ReleaseInfo.latest();
                ReleaseInfo info = ReleaseInfo.parse(data, VerbaUpdates.arm64());
                VerbaUpdates.prefs(this).edit().putLong("checked", System.currentTimeMillis())
                        .putString("metadata", data).apply();
                runOnUiThread(() -> { if (alive()) offer(info); });
            } catch (IOException | RuntimeException e) {
                runOnUiThread(() -> panel("无法检查更新", "请确认电视可以访问 GitHub，然后重试。", "重试", this::refresh));
            }
        });
    }

    private void offer(ReleaseInfo info) {
        update = info;
        if (info.code <= VerbaUpdates.installedCode(this)) {
            panel("已是最新版本", "当前安装的版本无需更新。", null, null);
            return;
        }
        panel("新版本 " + info.version, "安装包约 " + (info.size + 1048575) / 1048576 +
                " MB。更新会保留账号、设置和字幕缓存。\n下载后请在系统界面确认安装。", "下载更新", this::begin);
        cancel.setText("稍后");
    }

    private void begin() {
        if (Build.VERSION.SDK_INT >= 26 && !getPackageManager().canRequestPackageInstalls()) {
            panel("允许安装更新", "请在系统设置中允许 Verba TV 安装应用，返回后继续。", "打开设置", () -> {
                try {
                    startActivityForResult(new Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                            Uri.parse("package:" + getPackageName())), SOURCES);
                } catch (RuntimeException e) {
                    panel("请在系统设置中授权", "在安全设置的「安装未知应用」中允许 Verba TV。", "继续", this::begin);
                }
            });
            return;
        }
        panel("正在下载 " + update.version, "准备下载…", null, null);
        cancel.setText("取消");
        bar.setVisibility(View.VISIBLE);
        bar.setProgress(0);
        task = VerbaUpdates.WORKER.submit(this::fetch);
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == SOURCES && update != null) begin();
    }

    private void fetch() {
        File tmp = null;
        try {
            tmp = File.createTempFile("verba-", ".apk", getCacheDir());
            update.download(tmp, percent -> runOnUiThread(() -> {
                if (alive()) {
                    bar.setProgress(percent);
                    message.setText(percent < 100 ? "已下载 " + percent + "%" : "正在校验安装包和签名…");
                }
            }));
            if (Thread.currentThread().isInterrupted()) return;
            verify(tmp);
            File target = new File(getCacheDir(), "verba-update.apk");
            if (!tmp.renameTo(target)) throw new IOException("写入失败");
            VerbaUpdates.prefs(this).edit().putInt("downloaded", update.code).apply();
            runOnUiThread(() -> {
                if (!alive()) return;
                ready = target;
                panel("更新已就绪", "安装包和签名已验证。请在系统界面确认安装。", "安装", this::install);
                if (foreground) install();
            });
        } catch (Exception e) {
            runOnUiThread(() -> panel("更新未完成", "下载或验证失败，未更改已安装的版本。请检查网络与存储空间。", "重试", this::begin));
        } finally {
            if (tmp != null) tmp.delete();
        }
    }

    private void verify(File file) throws Exception {
        PackageManager pm = getPackageManager();
        int flags = Build.VERSION.SDK_INT >= 28 ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
        PackageInfo current = pm.getPackageInfo(getPackageName(), flags);
        PackageInfo apk = pm.getPackageArchiveInfo(file.getAbsolutePath(), flags);
        if (apk == null || !getPackageName().equals(apk.packageName) || !update.version.equals(apk.versionName)
                || code(apk) != update.code || code(apk) <= code(current)) throw new IOException("版本不匹配");
        Signature[] old = signers(current), next = signers(apk);
        if (old == null || next == null || old.length != 1 || next.length != 1 || !old[0].equals(next[0]))
            throw new IOException("签名不匹配");
    }

    private static long code(PackageInfo p) {
        return Build.VERSION.SDK_INT >= 28 ? p.getLongVersionCode() : p.versionCode;
    }

    private static Signature[] signers(PackageInfo p) {
        return Build.VERSION.SDK_INT >= 28 ? p.signingInfo.getApkContentsSigners() : p.signatures;
    }

    private void install() {
        if (ready == null || !ready.isFile()) { begin(); return; }
        try {
            Uri uri = FileProvider.getUriForFile(this, getPackageName() + ".update_provider", ready);
            Intent prompt = new Intent(Intent.ACTION_VIEW).setDataAndType(uri, "application/vnd.android.package-archive")
                    .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION);
            prompt.setClipData(ClipData.newRawUri("Verba TV", uri));
            startActivity(prompt);
            finish();
        } catch (RuntimeException e) {
            panel("无法打开安装程序", "请检查系统的安装权限后重试。", "重试", this::install);
        }
    }

    private boolean alive() { return !isFinishing() && !isDestroyed(); }
    @Override protected void onResume() { super.onResume(); foreground = true; }
    @Override protected void onPause() { foreground = false; super.onPause(); }
    @Override protected void onDestroy() {
        if (task != null) task.cancel(true);
        super.onDestroy();
    }

    private void panel(String heading, String detail, String action, Runnable click) {
        if (!alive()) return;
        title.setText(heading);
        message.setText(detail);
        bar.setVisibility(View.GONE);
        cancel.setText("返回");
        primary.setVisibility(action == null ? View.GONE : View.VISIBLE);
        if (action == null) { cancel.requestFocus(); return; }
        primary.setText(action);
        primary.setOnClickListener(v -> click.run());
        primary.requestFocus();
    }

    private int dp(float n) { return Math.round(n * getResources().getDisplayMetrics().density); }
    private TextView label(String text, float size, int color) {
        TextView view = new TextView(this);
        view.setText(text);
        view.setTextColor(color);
        view.setTextSize(size);
        return view;
    }
    private GradientDrawable tile(int color, float radius) {
        GradientDrawable bg = new GradientDrawable();
        bg.setColor(color);
        bg.setCornerRadius(dp(radius));
        return bg;
    }
    private TextView button(String text) {
        TextView b = label(text, 16, 0xffecf5fc);
        b.setGravity(Gravity.CENTER);
        b.setFocusable(true);
        b.setClickable(true);
        b.setBackground(tile(0xff203145, 11));
        b.setOnFocusChangeListener((v, focused) -> {
            b.setTextColor(focused ? 0xff07151b : 0xffecf5fc);
            b.setBackground(tile(focused ? 0xff5de8d0 : 0xff203145, 11));
        });
        return b;
    }
}
