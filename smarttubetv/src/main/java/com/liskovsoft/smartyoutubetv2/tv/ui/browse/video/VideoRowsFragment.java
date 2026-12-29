package com.liskovsoft.smartyoutubetv2.tv.ui.browse.video;

import android.os.Bundle;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import com.liskovsoft.smartyoutubetv2.common.app.models.data.Video;
import androidx.annotation.Nullable;
import androidx.leanback.widget.VerticalGridView;
import com.liskovsoft.smartyoutubetv2.common.app.presenters.BrowsePresenter;
import com.liskovsoft.smartyoutubetv2.common.app.presenters.interfaces.VideoGroupPresenter;

public class VideoRowsFragment extends MultipleRowsFragment {
    private static final int NO_ALIGN = Integer.MIN_VALUE;
    private SpotlightView spotlight;
    private int previewHeight;
    private int baseOffset = NO_ALIGN;
    private boolean spotlightExpanded;

    @Override
    public View onCreateView(LayoutInflater inflater, ViewGroup container, Bundle state) {
        View shelves = super.onCreateView(inflater, container, state);
        FrameLayout root = new FrameLayout(inflater.getContext());
        root.setBackgroundColor(0xff080e17);
        root.addView(shelves, -1, -1);
        spotlight = new SpotlightView(inflater.getContext());
        spotlight.setVisibility(View.INVISIBLE);
        spotlight.setAlpha(0f);
        spotlightExpanded = false;
        previewHeight = Math.round(getResources().getDisplayMetrics().heightPixels * .34f);
        root.addView(spotlight, -1, previewHeight);
        return root;
    }

    @Override
    public void setAlignment(int offset) {
        if (offset != NO_ALIGN) {
            baseOffset = offset;
        }
        applySpotlightAlignment(spotlightExpanded);
    }

    private void applySpotlightAlignment(boolean expanded) {
        // BrowseSupportFragment can set the offset before the fragment is attached.
        // RowsSupportFragment stores it and replays it in onViewCreated.
        VerticalGridView grid = getVerticalGridView();
        if (grid == null || spotlight == null) {
            super.setAlignment(baseOffset);
            return;
        }

        float density = grid.getResources().getDisplayMetrics().density;
        int collapsed = baseOffset != NO_ALIGN ? baseOffset : Math.round(84 * density);
        // Keep the permanent offset independent of the current view's temporary preview.
        super.setAlignment(collapsed);
        if (expanded) {
            grid.setWindowAlignmentOffset(previewHeight + Math.round(30 * density));
        }
        grid.requestLayout();
    }

    private void setSpotlightExpanded(boolean expand, boolean animate) {
        if (spotlight == null) return;
        if (spotlightExpanded == expand && (expand == (spotlight.getVisibility() == View.VISIBLE))) {
            return;
        }
        spotlightExpanded = expand;
        applySpotlightAlignment(expand);
        spotlight.animate().cancel();
        if (expand) {
            spotlight.setVisibility(View.VISIBLE);
            if (animate) {
                spotlight.animate().translationY(0f).alpha(1f).setDuration(180).withEndAction(null).start();
            } else {
                spotlight.setTranslationY(0f);
                spotlight.setAlpha(1f);
            }
        } else if (animate) {
            spotlight.animate().translationY(-previewHeight).alpha(0f).setDuration(180)
                    .withEndAction(() -> {
                        if (spotlight != null && !spotlightExpanded) {
                            spotlight.setVisibility(View.INVISIBLE);
                        }
                    }).start();
        } else {
            spotlight.setTranslationY(-previewHeight);
            spotlight.setAlpha(0f);
            spotlight.setVisibility(View.INVISIBLE);
        }
    }

    @Override
    public void clear() {
        super.clear();
        if (spotlight != null) {
            spotlight.clear();
            setSpotlightExpanded(false, false);
        }
    }

    @Override
    protected void onSelectedBackground(Video video) {
        if (spotlight == null) return;
        boolean topRow = getSelectedPosition() <= 0;
        if (topRow) {
            boolean wasHidden = spotlight.getVisibility() != View.VISIBLE;
            spotlight.bind(video, true);
            setSpotlightExpanded(true, !wasHidden);
        } else {
            setSpotlightExpanded(false, true);
        }
    }

    @Override
    public void onDestroyView() {
        if (spotlight != null) spotlight.release();
        spotlight = null;
        spotlightExpanded = false;
        super.onDestroyView();
    }

    @Override
    public void onCreate(@Nullable Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        if (getMainFragmentAdapter().getFragmentHost() != null) {
            getMainFragmentAdapter().getFragmentHost().notifyDataReady(getMainFragmentAdapter());
        }
    }

    @Override
    protected VideoGroupPresenter getMainPresenter() {
        return BrowsePresenter.instance(getContext());
    }

    @Override
    public void setExpand(boolean expand) {
        // force expand by default
        super.setExpand(true);
    }
}
