package com.liskovsoft.smartyoutubetv2.tv.ui.dialogs;

import android.content.Context;
import android.util.AttributeSet;
import android.view.View;
import android.widget.LinearLayout;
import android.widget.TextView;
import androidx.leanback.widget.OnChildViewHolderSelectedListener;
import androidx.leanback.widget.VerticalGridView;
import androidx.recyclerview.widget.RecyclerView;
import com.liskovsoft.smartyoutubetv2.tv.R;

/** The header stays outside Leanback's scrolling viewport, including in nested dialogs. */
public final class PreferencePanel extends LinearLayout {
    private VerticalGridView list;
    private TextView counter;
    private final OnChildViewHolderSelectedListener selection = new OnChildViewHolderSelectedListener() {
        @Override
        public void onChildViewHolderSelected(RecyclerView parent, RecyclerView.ViewHolder child,
                int position, int subposition) {
            updatePosition(position);
        }
    };

    public PreferencePanel(Context context, AttributeSet attrs) {
        super(context, attrs);
    }

    @Override
    protected void onAttachedToWindow() {
        super.onAttachedToWindow();
        counter = findViewById(R.id.verba_position);
        View items = findViewById(android.R.id.list);
        // PreferenceFragment and the list dialog inflate two different list resource IDs.
        if (items == null) items = findViewById(R.id.list);
        if (!(items instanceof VerticalGridView)) return;
        list = (VerticalGridView) items;
        float d = getResources().getDisplayMetrics().density;
        list.setPadding(0, Math.round(6 * d), 0, Math.round(22 * d));
        list.setClipToPadding(true);
        list.setWindowAlignment(VerticalGridView.WINDOW_ALIGN_BOTH_EDGE);
        list.setWindowAlignmentPreferKeyLineOverHighEdge(false);
        list.setWindowAlignmentOffsetPercent(50);
        list.setWindowAlignmentOffset(0);
        list.setItemAlignmentOffsetPercent(50);
        list.setItemAlignmentOffset(0);
        list.addOnChildViewHolderSelectedListener(selection);
        updatePosition(list.getSelectedPosition());
    }

    private void updatePosition(int position) {
        int count = list.getAdapter() == null ? 0 : list.getAdapter().getItemCount();
        boolean visible = position >= 0 && position < count && count > 1;
        counter.setVisibility(visible ? VISIBLE : GONE);
        if (visible) counter.setText((position + 1) + " / " + count);
    }

    @Override
    protected void onDetachedFromWindow() {
        if (list != null) list.removeOnChildViewHolderSelectedListener(selection);
        list = null;
        super.onDetachedFromWindow();
    }
}
