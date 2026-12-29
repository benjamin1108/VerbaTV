package dev.luma.tv.drive;

import android.content.Context;
import java.util.HashMap;
import java.util.Map;

/** In-memory persistence for JVM owner and migration checks. Device crypto requires Android. */
public final class DeviceVault {
    private static final Map<String,String> records = new HashMap<>();
    public static String read(Context context, String key) { return records.get(key); }
    public static void write(Context context, String key, String value) {
        if (value == null) records.remove(key);
        else records.put(key, value);
    }
}
