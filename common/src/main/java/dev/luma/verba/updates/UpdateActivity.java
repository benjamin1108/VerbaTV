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
    private TextView title, message, primary, cancel, percent, detail;
    private ProgressBar bar;
    private ReleaseInfo update;
    private Future<?> task;
    private boolean foreground;
    private File ready;
    private Cancel cancellation;
    private int generation;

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
        LinearLayout headline = new LinearLayout(this);
        headline.setGravity(Gravity.CENTER_VERTICAL);
        headline.addView(title, new LinearLayout.LayoutParams(0, -2, 1));
        percent = label("", 23, 0xff5de8d0);
        headline.addView(percent);
        panel.addView(headline);
        message = label("", 16, 0xffc5d4e1);
        message.setLineSpacing(dp(4), 1f);
        panel.addView(message);
        bar = new ProgressBar(this, null, android.R.attr.progressBarStyleHorizontal);
        bar.setMax(100);
        bar.setProgressTintList(android.content.res.ColorStateList.valueOf(0xff5de8d0));
        panel.addView(bar, -1, dp(25));
        detail = label("", 14, 0xffa6bbcf);
        detail.setPadding(0, dp(3), 0, 0);
        panel.addView(detail);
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
            try { offer(VerbaUpdates.parse(data)); return; }
            catch (IOException ignored) { }
        }
        refresh();
    }

    private void refresh() {
        panel("正在检查更新", "正在连接 GitHub Releases…", null, null);
        final int request = ++generation;
        task = VerbaUpdates.CHECKS.submit(() -> {
            try {
                String data = ReleaseInfo.latest();
                ReleaseInfo info = VerbaUpdates.parse(data);
                VerbaUpdates.prefs(this).edit().putLong("checked", System.currentTimeMillis())
                        .putString("metadata", data).apply();
                post(request, () -> offer(info));
            } catch (IOException | RuntimeException e) {
                post(request, () -> panel("无法检查更新", UpdateError.describe(e, true), "重试", this::refresh));
            }
        });
    }

    private void offer(ReleaseInfo info) {
        update = info;
        if (info.code <= VerbaUpdates.installedCode(this)) {
            panel("已是最新版本", "当前安装的版本无需更新。", null, null);
            return;
        }
        panel("新版本 " + info.version, "安装包 " + UpdateDisplay.amount(info.size) + "，将保留账号、设置和字幕缓存。\n下载后请在系统界面确认安装。", "下载更新", this::begin);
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
        panel("正在下载 " + update.version, "正在连接 GitHub…", null, null);
        cancel.setText("取消");
        percent.setText("0%");
        percent.setVisibility(View.VISIBLE);
        detail.setText("取消后保留已完成的部分，下次可继续下载");
        detail.setVisibility(View.VISIBLE);
        bar.setVisibility(View.VISIBLE);
        bar.setProgress(0);
        final int request = ++generation;
        Cancel token = new Cancel();
        cancellation = token;
        task = VerbaUpdates.DOWNLOADS.submit(() -> fetch(request, token));
    }

    @Override protected void onActivityResult(int request, int result, Intent data) {
        super.onActivityResult(request, result, data);
        if (request == SOURCES && update != null) begin();
    }

    private void post(int request, Runnable callback) {
        runOnUiThread(() -> {
            if (alive() && request == generation) callback.run();
        });
    }

    private final Runnable waiting = () -> {
        if (alive()) message.setText("等待 GitHub 响应，仍在下载…");
    };

    private void display(Download.Status status) {
        int progress = (int) (100L * status.bytes / status.total);
        bar.setProgress(progress);
        percent.setText(progress + "%");
        message.setText(UpdateDisplay.speed(status));
        detail.setText(UpdateDisplay.detail(status));
        message.removeCallbacks(waiting);
        if (!status.verifying) message.postDelayed(waiting, 5500);
    }

    private void fetch(int request, Cancel token) {
        File target = new File(getCacheDir(), "verba-update.apk");
        try {
            boolean cached = target.length() == update.size &&
                    VerbaUpdates.prefs(this).getInt("downloaded", 0) == update.code;
            if (cached) {
                post(request, () -> message.setText("正在校验已下载的安装包…"));
                try { update.verify(target, token); }
                catch (UpdateError invalid) { target.delete(); cached = false; }
            }
            File tmp = cached ? target : new Download(update).fetch(getCacheDir(), token,
                    status -> post(request, () -> display(status)));
            token.check();
            try { verify(tmp); }
            catch (UpdateError invalid) { tmp.delete(); throw invalid; }
            token.check();
            if (!cached && !tmp.renameTo(target)) throw new UpdateError("保存失败，请检查电视存储空间");
            VerbaUpdates.prefs(this).edit().putInt("downloaded", update.code).apply();
            post(request, () -> {
                ready = target;
                panel("更新已就绪", "文件与签名已验证，请在系统界面确认安装。", "安装", this::install);
                if (foreground) install();
            });
        } catch (Exception e) {
            post(request, () -> panel("更新未完成", UpdateError.describe(e, false) +
                    "。当前版本未更改。", "重试", this::begin));
        }
    }

    private void verify(File file) throws Exception {
        PackageManager pm = getPackageManager();
        int flags = Build.VERSION.SDK_INT >= 28 ? PackageManager.GET_SIGNING_CERTIFICATES : PackageManager.GET_SIGNATURES;
        PackageInfo current = pm.getPackageInfo(getPackageName(), flags);
        // Android 9/10 only collect archive certificates when GET_SIGNATURES is also
        // requested. Still require the current APK contents signer on API 28+.
        int archiveFlags = flags | PackageManager.GET_SIGNATURES;
        PackageInfo apk = pm.getPackageArchiveInfo(file.getAbsolutePath(), archiveFlags);
        if (apk == null || !getPackageName().equals(apk.packageName))
            throw new UpdateError("安装包信息无效，已阻止安装");
        update.verifyIdentity(apk.packageName, apk.versionName, code(current), code(apk),
                signers(current), signers(apk));
    }

    private static long code(PackageInfo p) {
        return Build.VERSION.SDK_INT >= 28 ? p.getLongVersionCode() : p.versionCode;
    }

    private static Signature[] signers(PackageInfo p) {
        if (Build.VERSION.SDK_INT < 28) return p.signatures;
        return p.signingInfo == null ? null : p.signingInfo.getApkContentsSigners();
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
    @Override public void finish() {
        stopTask();
        super.finish();
    }

    private void stopTask() {
        if (message != null) message.removeCallbacks(waiting);
        generation++;
        if (cancellation != null) cancellation.cancel();
        if (task != null) task.cancel(true);
    }

    @Override protected void onDestroy() {
        stopTask();
        super.onDestroy();
    }

    private void panel(String heading, String description, String action, Runnable click) {
        if (!alive()) return;
        message.removeCallbacks(waiting);
        title.setText(heading);
        message.setText(description);
        bar.setVisibility(View.GONE);
        percent.setVisibility(View.GONE);
        detail.setVisibility(View.GONE);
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
