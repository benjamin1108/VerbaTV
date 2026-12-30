package dev.luma.verba.updates;

import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;

import java.io.File;
import java.io.IOException;
import java.lang.ref.WeakReference;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

public final class VerbaUpdates {
    private static final long PERIOD = 6 * 60 * 60 * 1000L;
    static final ExecutorService CHECKS = Executors.newFixedThreadPool(2);
    static final ExecutorService DOWNLOADS = Executors.newSingleThreadExecutor();
    private static final AtomicBoolean CHECKING = new AtomicBoolean();
    private static final Handler MAIN = new Handler(Looper.getMainLooper());

    static {
        if (android.util.Log.isLoggable("VerbaUpdate", android.util.Log.DEBUG)) {
            UpdateTrace.sink = message -> android.util.Log.d("VerbaUpdate", message);
        }
    }

    private VerbaUpdates() {}

    static SharedPreferences prefs(Context context) {
        return context.getSharedPreferences("verba.updates", Context.MODE_PRIVATE);
    }

    public static boolean enabled(Context context) {
        return prefs(context).getBoolean("auto", true);
    }

    public static void enable(Context context, boolean enabled) {
        prefs(context).edit().putBoolean("auto", enabled).remove("checked").apply();
    }

    static ReleaseInfo parse(String raw) throws IOException {
        return ReleaseInfo.parse(raw, Build.SUPPORTED_ABIS);
    }

    static int installedCode(Context context) {
        try { return context.getPackageManager().getPackageInfo(context.getPackageName(), 0).versionCode; }
        catch (android.content.pm.PackageManager.NameNotFoundException e) { throw new IllegalStateException(e); }
    }

    public static void show(Context context) {
        Intent intent = new Intent(context, UpdateActivity.class);
        if (!(context instanceof Activity)) intent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK);
        context.startActivity(intent);
    }

    // Run only from the browse screen. A result arriving during playback waits until the next visit.
    public static void onBrowse(Activity activity) {
        if (!ReleaseInfo.PACKAGE.equals(activity.getPackageName()) || !enabled(activity)) return;
        WeakReference<Activity> host = new WeakReference<>(activity);
        MAIN.postDelayed(() -> {
            Activity screen = host.get();
            if (available(screen) && CHECKING.compareAndSet(false, true)) {
                Context app = screen.getApplicationContext();
                CHECKS.execute(() -> check(app, host));
            }
        }, 3500);
    }

    private static boolean available(Activity a) {
        return a != null && !a.isFinishing() && !a.isDestroyed() && a.hasWindowFocus() && enabled(a);
    }

    private static void check(Context app, WeakReference<Activity> host) {
        SharedPreferences p = prefs(app);
        try {
            int current = installedCode(app);
            File archive = new File(app.getCacheDir(), "verba-update.apk");
            if (archive.isFile() && p.getInt("downloaded", 0) <= current) archive.delete();
            long now = System.currentTimeMillis();
            long age = now - p.getLong("checked", 0);
            String raw = p.getString("metadata", null);
            if (raw == null || age < 0 || age >= PERIOD) {
                long attemptAge = now - p.getLong("attempt", 0);
                if (attemptAge >= 0 && attemptAge < 5 * 60 * 1000L) return;
                p.edit().putLong("attempt", now).apply();
                raw = ReleaseInfo.latest();
                parse(raw);
                p.edit().putString("metadata", raw).putLong("checked", now).apply();
            }
            ReleaseInfo update = parse(raw);
            long since = now - p.getLong("prompt", 0);
            if (update.code <= current || (p.getInt("notified", 0) == update.code &&
                    since >= 0 && since < 24 * 60 * 60 * 1000L)) return;
            String metadata = raw;
            MAIN.post(() -> {
                Activity screen = host.get();
                if (!available(screen)) return;
                screen.startActivity(new Intent(screen, UpdateActivity.class).putExtra("metadata", metadata));
                p.edit().putInt("notified", update.code).putLong("prompt", now).apply();
            });
        } catch (IOException | RuntimeException ignored) {
            // A failed background check must not interrupt browsing.
        } finally {
            CHECKING.set(false);
        }
    }
}
