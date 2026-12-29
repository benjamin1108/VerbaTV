package com.liskovsoft.smartyoutubetv2.tv.presenter;

import android.content.Context;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;
import android.widget.TextView;
import androidx.leanback.widget.Presenter;
import com.liskovsoft.smartyoutubetv2.common.app.models.data.SettingsItem;
import com.liskovsoft.smartyoutubetv2.common.prefs.MainUIData;
import com.liskovsoft.smartyoutubetv2.tv.R;
import com.liskovsoft.smartyoutubetv2.tv.util.ViewUtil;

public class SettingsCardPresenter extends Presenter {
    @Override
    public ViewHolder onCreateViewHolder(ViewGroup parent) {
        Context context = parent.getContext();
        View tile = LayoutInflater.from(context).inflate(R.layout.settings_card, parent, false);
        TextView label = tile.findViewById(R.id.settings_title);
        ViewUtil.setTextScrollSpeed(label, MainUIData.instance(context).getCardTextScrollSpeed());
        tile.setOnFocusChangeListener((v, focused) -> {
            float scale = focused ? 1.018f : 1f;
            v.animate().scaleX(scale).scaleY(scale).setDuration(125).start();
            if (focused) ViewUtil.enableMarquee(label);
            else ViewUtil.disableMarquee(label);
        });
        return new ViewHolder(tile);
    }

    @Override
    public void onBindViewHolder(ViewHolder holder, Object item) {
        SettingsItem setting = (SettingsItem) item;
        TextView label = holder.view.findViewById(R.id.settings_title);
        ImageView symbol = holder.view.findViewById(R.id.settings_image);
        label.setText(setting.title);
        boolean captions = holder.view.getContext().getString(R.string.verba_captions).equals(setting.title);
        symbol.setImageResource(captions ? R.drawable.verba_spark : Math.max(0, setting.imageResId));
    }

    @Override
    public void onUnbindViewHolder(ViewHolder holder) {
        TextView label = holder.view.findViewById(R.id.settings_title);
        ViewUtil.disableMarquee(label);
    }
}
