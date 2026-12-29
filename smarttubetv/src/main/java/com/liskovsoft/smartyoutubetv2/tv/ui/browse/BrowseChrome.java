package com.liskovsoft.smartyoutubetv2.tv.ui.browse;

import android.graphics.drawable.Drawable;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.View;
import android.view.ViewGroup;
import android.view.ViewTreeObserver;
import android.widget.ImageView;
import android.widget.TextView;
import androidx.leanback.widget.SearchOrbView;
import com.liskovsoft.smartyoutubetv2.tv.R;

/** Persistent section switcher. Other Leanback screens also inflate the shared title layout. */
final class BrowseChrome {
    private BrowseChrome() {}

    static void install(View title, Runnable openRail, Runnable openSettings) {
        if (title == null) return;
        float d = title.getResources().getDisplayMetrics().density;
        ViewGroup.MarginLayoutParams frame = (ViewGroup.MarginLayoutParams) title.getLayoutParams();
        frame.setMargins(0, 0, 0, 0);
        frame.setMarginStart(0);
        frame.setMarginEnd(0);
        frame.height = Math.round(88 * d);
        title.setLayoutParams(frame);
        int edge = Math.round(56 * d);
        title.setPaddingRelative(edge, 0, edge, Math.round(4 * d));
        title.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM,
                new int[]{0xff080e17, 0xff080e17, 0xfa080e17, 0xf5080e17, 0x00080e17}));
        title.setElevation(12 * d);
        TextView label = title.findViewById(R.id.verba_section);
        // Give the PIP marquee only what is left after the brand and optional clock.
        View brand = title.findViewById(R.id.verba_brand);
        View actions = (View) label.getParent();
        View.OnLayoutChangeListener fit = (v,l,t,r,b,ol,ot,or,ob) -> {
            int width = title.getWidth() - title.getPaddingLeft() - title.getPaddingRight()
                    - brand.getWidth() - Math.round(16 * d);
            ViewGroup.LayoutParams params = actions.getLayoutParams();
            if (width > 0 && params.width != width) {
                params.width = width;
                actions.setLayoutParams(params);
            }
        };
        title.addOnLayoutChangeListener(fit);
        brand.addOnLayoutChangeListener(fit);
        label.setVisibility(View.VISIBLE);
        label.setOnClickListener(v -> openRail.run());
        Drawable icon = label.getCompoundDrawablesRelative()[0].mutate();
        icon.setTintList(title.getResources().getColorStateList(R.color.verba_action_ink));
        label.setCompoundDrawablesRelativeWithIntrinsicBounds(icon, null, null, null);
        SearchOrbView settings = title.findViewById(R.id.verba_settings);
        settings.setOnOrbClickedListener(v -> openSettings.run());
        for (int id : new int[]{R.id.title_orb, R.id.account_orb, R.id.verba_studio_orb,
                R.id.verba_settings, R.id.language_orb, R.id.exit_pip}) {
            SearchOrbView orb = title.findViewById(id);
            View disk = orb.findViewById(R.id.search_orb);
            ImageView symbol = orb.findViewById(R.id.icon);
            disk.getLayoutParams().width = disk.getLayoutParams().height = Math.round(40 * d);
            symbol.getLayoutParams().width = symbol.getLayoutParams().height = Math.round(22 * d);
            // Keep avatars in full colour. The state drawable replaces Leanback's pulsing fill.
            disk.setBackgroundResource(R.drawable.verba_orb);
        }
        // The account tooltip owns the orb's listener and can replace it after a profile change.
        // Observe the focus path without replacing listeners or holding a detached activity.
        View.OnAttachStateChangeListener attach = new View.OnAttachStateChangeListener() {
            private final ViewTreeObserver.OnGlobalFocusChangeListener observer = (oldView, newView) -> {
                paint(oldView, false);
                paint(newView, true);
            };

            private void paint(View view, boolean focused) {
                if (!(view instanceof SearchOrbView) || view.getParent() != settings.getParent()) return;
                SearchOrbView orb = (SearchOrbView) view;
                View disk = orb.findViewById(R.id.search_orb);
                ImageView icon = orb.findViewById(R.id.icon);
                disk.setActivated(focused);
                int tint = orb.getOrbColors().iconColor;
                // A transparent icon filter denotes a full-colour avatar or a flag.
                if (tint != 0 || view.getId() == R.id.title_orb) {
                    icon.setColorFilter(focused ? 0xff080e17 : tint);
                }
            }

            @Override public void onViewAttachedToWindow(View v) {
                v.getViewTreeObserver().addOnGlobalFocusChangeListener(observer);
                paint(v.findFocus(), true);
            }

            @Override public void onViewDetachedFromWindow(View v) {
                v.getViewTreeObserver().removeOnGlobalFocusChangeListener(observer);
            }
        };
        title.addOnAttachStateChangeListener(attach);
        if (title.isAttachedToWindow()) attach.onViewAttachedToWindow(title);
    }

    static void section(View title, String name, boolean settingsEnabled) {
        TextView label = title.findViewById(R.id.verba_section);
        if (label == null) return;
        if (!TextUtils.equals(label.getText(), name)) label.setText(name);
        title.findViewById(R.id.verba_settings).setVisibility(settingsEnabled ? View.VISIBLE : View.GONE);
    }
}
