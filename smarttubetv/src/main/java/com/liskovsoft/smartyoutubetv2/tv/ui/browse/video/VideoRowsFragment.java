package com.liskovsoft.smartyoutubetv2.tv.ui.browse.video;

import android.os.Bundle;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.FrameLayout;
import com.liskovsoft.smartyoutubetv2.common.app.models.data.Video;
import androidx.annotation.Nullable;
import com.liskovsoft.smartyoutubetv2.common.app.presenters.BrowsePresenter;
import com.liskovsoft.smartyoutubetv2.common.app.presenters.interfaces.VideoGroupPresenter;

public class VideoRowsFragment extends MultipleRowsFragment {
    private SpotlightView spotlight;
    private int previewHeight;

    @Override
    public View onCreateView(LayoutInflater inflater, ViewGroup container, Bundle state) {
        View shelves = super.onCreateView(inflater, container, state);
        FrameLayout root = new FrameLayout(inflater.getContext());
        root.setBackgroundColor(0xff080e17);
        root.addView(shelves, -1, -1);
        spotlight = new SpotlightView(inflater.getContext());
        previewHeight = Math.round(getResources().getDisplayMetrics().heightPixels * .435f);
        root.addView(spotlight, -1, previewHeight);
        return root;
    }

    @Override
    public void setAlignment(int offset) {
        super.setAlignment(spotlight == null ? offset :
                previewHeight + Math.round(35 * getResources().getDisplayMetrics().density));
    }

    @Override
    protected void onSelectedBackground(Video video) {
        if (spotlight != null) spotlight.bind(video, getSelectedPosition() <= 0);
    }

    @Override
    public void onDestroyView() {
        if (spotlight != null) spotlight.release();
        spotlight = null;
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
