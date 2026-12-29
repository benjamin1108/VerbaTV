package com.liskovsoft.smartyoutubetv2.tv.ui.browse.dialog;

import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.widget.LinearLayout;

/** Consume horizontal navigation within the action strip before Leanback opens its sidebar. */
public final class GuestActionsLayout extends LinearLayout {
    public GuestActionsLayout(Context context, AttributeSet attrs) {
        super(context, attrs);
    }

    @Override
    public View focusSearch(View focused, int direction) {
        if (direction == FOCUS_LEFT || direction == FOCUS_RIGHT) {
            int next = direction == FOCUS_LEFT ? focused.getNextFocusLeftId() : focused.getNextFocusRightId();
            View target = next == NO_ID ? null : findViewById(next);
            if (target != null && target.isFocusable()) return target;
            boolean rtl = getLayoutDirection() == LAYOUT_DIRECTION_RTL;
            if (direction == (rtl ? FOCUS_LEFT : FOCUS_RIGHT)) return focused;
        }
        return super.focusSearch(focused, direction);
    }
}
