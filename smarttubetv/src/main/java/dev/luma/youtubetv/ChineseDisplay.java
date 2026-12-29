package dev.luma.youtubetv;

import android.content.Context;
import android.os.Build;
import android.text.Spanned;
import android.text.SpannableString;
import android.text.TextUtils;
import java.util.Locale;
import java.util.regex.Pattern;

/** Convert display copies only. Never modify channel names, searches, URLs or API payloads in the model. */
public final class ChineseDisplay {
    private static final Pattern KANA = Pattern.compile("[\\u3040-\\u30ff\\uac00-\\ud7a3]");
    private static final Pattern HAN = Pattern.compile("[\\u3400-\\u9fff]");
    private ChineseDisplay() { }

    public static String title(Context context, String source) {
        if (source == null || context == null) return source;
        Locale lang = context.getResources().getConfiguration().locale;
        return "zh".equals(lang.getLanguage()) && "CN".equals(lang.getCountry()) ? simplify(source) : source;
    }

    public static CharSequence metadata(Context context, CharSequence source) {
        if (source == null) return null;
        String result = title(context, source.toString());
        if (TextUtils.equals(result, source)) return source;
        if (!(source instanceof Spanned)) return result;
        if (result.length() != source.length()) return source;
        SpannableString styled = new SpannableString(result);
        TextUtils.copySpansFrom((Spanned)source, 0, source.length(), Object.class, styled, 0);
        return styled;
    }

    static String simplify(String text) {
        if (Build.VERSION.SDK_INT < 29 || !HAN.matcher(text).find() || KANA.matcher(text).find()) return text;
        return Script.apply(text);
    }

    @androidx.annotation.RequiresApi(29)
    private static final class Script {
        // Used on the UI thread only. Older or reduced ICU builds keep the source.
        private static android.icu.text.Transliterator converter;
        private static boolean unavailable;
        static String apply(String text) {
            if (unavailable) return text;
            try {
                if (converter == null) converter = android.icu.text.Transliterator.getInstance("Traditional-Simplified");
                return converter.transliterate(text);
            } catch (RuntimeException missingData) {
                unavailable = true;
                return text;
            }
        }
    }
}
