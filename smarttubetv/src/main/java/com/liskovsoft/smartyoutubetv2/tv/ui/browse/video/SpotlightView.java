package com.liskovsoft.smartyoutubetv2.tv.ui.browse.video;

import dev.luma.youtubetv.ChineseDisplay;
import android.content.Context;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.text.TextUtils;
import android.view.Gravity;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import com.bumptech.glide.Glide;
import com.bumptech.glide.RequestManager;
import com.bumptech.glide.load.resource.drawable.DrawableTransitionOptions;
import com.liskovsoft.smartyoutubetv2.common.app.models.data.Video;
import com.liskovsoft.smartyoutubetv2.tv.R;

/** An unfocusable preview. The selected shelf item remains the only play target. */
final class SpotlightView extends FrameLayout {
    private final ImageView artwork;
    private final LinearLayout copy;
    private final TextView headline;
    private final TextView contextLine;
    private final TextView metadata;
    private final RequestManager requests;
    private String backdrop;
    private String thumbnail;
    private final Runnable loadImage = this::loadImage;

    SpotlightView(Context context) {
        super(context);
        setImportantForAccessibility(IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS);
        setBackgroundColor(0xff080e17);
        requests = Glide.with(context);
        int width = getResources().getDisplayMetrics().widthPixels;
        artwork = new ImageView(context);
        artwork.setScaleType(ImageView.ScaleType.CENTER_CROP);
        addView(artwork, new LayoutParams(width * 62 / 100, -1, Gravity.RIGHT));
        scrim(GradientDrawable.Orientation.LEFT_RIGHT, width * 62 / 100, -1, Gravity.RIGHT,
                0xff080e17, 0xdf080e17, 0x55080e17, 0x00080e17, 0x00080e17);
        scrim(GradientDrawable.Orientation.TOP_BOTTOM, -1, dp(96), Gravity.TOP, 0xe8080e17, 0x00080e17);
        scrim(GradientDrawable.Orientation.BOTTOM_TOP, -1, dp(72), Gravity.BOTTOM, 0xff080e17, 0x00080e17);

        copy = new LinearLayout(context);
        copy.setOrientation(LinearLayout.VERTICAL);
        copy.setGravity(Gravity.CENTER_VERTICAL);
        addView(copy, new LayoutParams(width * 56 / 100, -1, Gravity.START));
        contextLine = line(copy, 13, 0xff5de8d0, 1);
        headline = line(copy, 24, 0xfff4f8fa, 2);
        headline.setTypeface(Typeface.DEFAULT_BOLD);
        headline.setPadding(0, dp(4), 0, dp(6));
        metadata = line(copy, 14, 0xffb4c4d3, 1);
    }

    private void scrim(GradientDrawable.Orientation direction, int w, int h, int gravity, int... colors) {
        View layer = new View(getContext());
        layer.setBackground(new GradientDrawable(direction, colors));
        addView(layer, new LayoutParams(w, h, gravity));
    }

    private TextView line(LinearLayout parent, int size, int color, int lines) {
        TextView v = new TextView(getContext());
        v.setTextSize(size);
        v.setTextColor(color);
        v.setTypeface(Typeface.create("sans-serif-medium", Typeface.NORMAL));
        v.setMaxLines(lines);
        v.setEllipsize(TextUtils.TruncateAt.END);
        parent.addView(v, -1, -2);
        return v;
    }

    private int dp(int value) {
        return Math.round(value * getResources().getDisplayMetrics().density);
    }

    void bind(Video video, boolean firstRow) {
        copy.setPadding(dp(55), firstRow ? dp(73) : 0, 0, dp(6));
        int category = video.isLive ? R.string.badge_live :
                video.isUpcoming ? R.string.verba_upcoming :
                video.isShorts ? R.string.header_shorts :
                video.hasVideo() ? R.string.verba_video :
                video.hasPlaylist() ? R.string.verba_playlist : R.string.verba_channel;
        String label = getResources().getString(category);
        if (!TextUtils.isEmpty(video.badge) && !label.equals(video.badge)) {
            label += "    ·    " + video.badge;
        }
        contextLine.setVisibility(firstRow ? GONE : VISIBLE);
        contextLine.setText(label);
        headline.setTextSize(firstRow ? 22 : 24);
        headline.setText(ChineseDisplay.title(getContext(), video.getTitle()));
        CharSequence details = ChineseDisplay.metadata(getContext(), video.getSecondTitle());
        metadata.setText(firstRow ? TextUtils.isEmpty(details) ? label : TextUtils.concat(label, "   ·   ", details) : details);
        if (TextUtils.equals(backdrop, video.bgImageUrl) && TextUtils.equals(thumbnail, video.getCardImageUrl())) return;
        removeCallbacks(loadImage);
        backdrop = video.bgImageUrl;
        thumbnail = video.getCardImageUrl();
        // Avoid a full-size fetch for every key repeat when holding the D-pad.
        postDelayed(loadImage, 130);
    }

    void clear() {
        removeCallbacks(loadImage);
        backdrop = null;
        thumbnail = null;
        contextLine.setText("");
        headline.setText("");
        metadata.setText("");
        requests.clear(artwork);
        artwork.setImageDrawable(null);
    }

    private void loadImage() {
        requests.load(TextUtils.isEmpty(backdrop) ? thumbnail : backdrop)
                .override(960, 540).centerCrop()
                .error(requests.load(thumbnail).override(640, 360).centerCrop().error(R.drawable.verba_preview))
                .transition(DrawableTransitionOptions.withCrossFade(180))
                .into(artwork);
    }

    void release() {
        removeCallbacks(loadImage);
        requests.clear(artwork);
    }
}
