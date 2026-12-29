package com.liskovsoft.smartyoutubetv2.tv.ui.browse.settings;

import android.os.Bundle;
import android.content.Context;
import android.view.View;
import androidx.leanback.widget.FocusHighlight;
import androidx.leanback.widget.VerticalGridView;
import android.widget.Toast;
import androidx.annotation.Nullable;
import androidx.leanback.widget.ArrayObjectAdapter;
import androidx.leanback.widget.OnItemViewClickedListener;
import androidx.leanback.widget.Presenter;
import androidx.leanback.widget.Row;
import androidx.leanback.widget.RowPresenter;
import androidx.leanback.widget.VerticalGridPresenter;
import com.liskovsoft.smartyoutubetv2.common.app.models.data.SettingsGroup;
import com.liskovsoft.smartyoutubetv2.common.app.models.data.SettingsItem;
import com.liskovsoft.smartyoutubetv2.common.app.presenters.BrowsePresenter;
import com.liskovsoft.smartyoutubetv2.common.prefs.GeneralData;
import com.liskovsoft.smartyoutubetv2.common.prefs.MainUIData;
import com.liskovsoft.smartyoutubetv2.common.utils.SimpleEditDialog;
import com.liskovsoft.smartyoutubetv2.common.utils.Utils;
import com.liskovsoft.smartyoutubetv2.tv.R;
import com.liskovsoft.smartyoutubetv2.tv.presenter.SettingsCardPresenter;
import com.liskovsoft.smartyoutubetv2.tv.ui.browse.interfaces.SettingsSection;
import com.liskovsoft.smartyoutubetv2.tv.ui.browse.video.GridFragmentHelper;
import com.liskovsoft.smartyoutubetv2.tv.ui.common.LeanbackActivity;
import com.liskovsoft.smartyoutubetv2.tv.ui.common.UriBackgroundManager;
import com.liskovsoft.smartyoutubetv2.tv.ui.mod.fragments.GridFragment;

import java.util.ArrayList;
import java.util.List;

public class SettingsGridFragment extends GridFragment implements SettingsSection {
    private static final String TAG = SettingsGridFragment.class.getSimpleName();
    private ArrayObjectAdapter mSettingsAdapter;
    private BrowsePresenter mMainPresenter;
    private UriBackgroundManager mBackgroundManager;
    private final List<SettingsGroup> mPendingUpdates = new ArrayList<>();

    @Override
    public void onCreate(@Nullable Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        mMainPresenter = BrowsePresenter.instance(getContext());
        mBackgroundManager = ((LeanbackActivity) getActivity()).getBackgroundManager();

        setupAdapter();
        setupEventListeners();
        applyPendingUpdates();

        if (getMainFragmentAdapter().getFragmentHost() != null) {
            getMainFragmentAdapter().getFragmentHost().notifyDataReady(getMainFragmentAdapter());
        }
    }

    @Override
    protected void showOrHideTitle() {
        // NOP. Always show Browse fragment title
    }

    @Override
    public void onViewCreated(View view, @Nullable Bundle state) {
        super.onViewCreated(view, state);
        View dock = view.findViewById(R.id.browse_grid_dock);
        dock.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            if (r - l != or - ol || b - t != ob - ot) sizePreview(v);
        });
        VerticalGridView grid = getBrowseGrid();
        grid.setWindowAlignment(VerticalGridView.WINDOW_ALIGN_BOTH_EDGE);
        grid.setWindowAlignmentPreferKeyLineOverHighEdge(false);
        float d = getResources().getDisplayMetrics().density;
        int height = getResources().getDisplayMetrics().heightPixels;
        int top = Math.round(Math.min(128 * d, Math.max(92 * d, (height - 276 * d) / 2)));
        grid.setPadding(grid.getPaddingLeft(), top, grid.getPaddingRight(), Math.round(26 * d));
        grid.setWindowAlignmentOffset(0);
        grid.setWindowAlignmentOffsetPercent(50);
        grid.setItemAlignmentOffset(0);
        grid.setItemAlignmentOffsetPercent(50);
        // A focused tile grows beyond its layout box. Leave room for its outline on all edges.
        grid.setClipToPadding(false);
        grid.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> {
            int inset = Math.round(6 * d);
            v.setClipBounds(new android.graphics.Rect(0, Math.max(0, v.getPaddingTop() - inset),
                    v.getWidth(), v.getHeight()));
        });
    }

    private boolean expanded = true;

    @Override
    protected void onGridExpanded(boolean expand) {
        expanded = expand;
        if (getView() != null) sizePreview(getView().findViewById(R.id.browse_grid_dock));
    }

    private void sizePreview(View dock) {
        int width = getResources().getDisplayMetrics().widthPixels;
        if (width == 0 || dock.getHeight() == 0) return;
        // Keep the five columns and the selected card stable while opening the sidebar.
        int rail = getResources().getDimensionPixelSize(R.dimen.lb_browse_rows_margin_start);
        float scale = expanded ? 1f : (width - rail) / (float) width;
        dock.setPivotX(dock.getLayoutDirection() == View.LAYOUT_DIRECTION_RTL ? dock.getWidth() : 0);
        dock.setPivotY(dock.getHeight() * .45f);
        dock.setScaleX(scale);
        dock.setScaleY(scale);
    }

    private void applyPendingUpdates() {
        for (SettingsGroup group : mPendingUpdates) {
            update(group);
        }

        mPendingUpdates.clear();
    }

    private void setupEventListeners() {
        setOnItemViewClickedListener(new ItemViewClickedListener());
    }

    private void setupAdapter() {
        VerticalGridPresenter presenter = new VerticalGridPresenter(FocusHighlight.ZOOM_FACTOR_NONE, false);
        presenter.enableChildRoundedCorners(getMainUIData().isUiTweakEnabled(MainUIData.UI_TWEAK_ROUNDED_CORNERS));
        presenter.setNumberOfColumns(Math.max(1, GridFragmentHelper.getMaxColsNum(getContext(), R.dimen.settings_card_width)));
        setGridPresenter(presenter);

        if (mSettingsAdapter == null) {
            SettingsCardPresenter gridPresenter = new SettingsCardPresenter();
            mSettingsAdapter = new ArrayObjectAdapter(gridPresenter);
            setAdapter(mSettingsAdapter);
        }
    }

    @Override
    public void clear() {
        if (mSettingsAdapter != null) {
            mSettingsAdapter.clear();
        }
    }

    @Override
    public boolean isEmpty() {
        if (mSettingsAdapter == null) {
            return mPendingUpdates.isEmpty();
        }

        return mSettingsAdapter.size() == 0;
    }

    @Override
    public void update(SettingsGroup group) {
        if (mSettingsAdapter == null) {
            mPendingUpdates.add(group);
            return;
        }

        // Always clear (continuation not supported)
        clear();

        if (group != null) {
            for (SettingsItem item : group.getItems()) {
                mSettingsAdapter.add(item);
            }
        }
    }

    private MainUIData getMainUIData() {
        return MainUIData.instance(getContext());
    }

    public static void openSetting(Context context, Runnable action) {
        String password = GeneralData.instance(context).getSettingsPassword();
        if (password == null) {
            action.run();
            return;
        }
        SimpleEditDialog.showPassword(context, context.getString(R.string.enter_settings_password), null,
                value -> {
                    if (!Utils.passwordMatch(password, value)) return false;
                    action.run();
                    return true;
                });
    }

    private final class ItemViewClickedListener implements OnItemViewClickedListener {
        @Override
        public void onItemClicked(Presenter.ViewHolder itemViewHolder, Object item,
                                  RowPresenter.ViewHolder rowViewHolder, Row row) {

            if (item instanceof SettingsItem) {
                openSetting(getContext(), ((SettingsItem) item).onClick);
            } else {
                Toast.makeText(getContext(), item.toString(), Toast.LENGTH_SHORT).show();
            }
        }
    }
}
