package dev.luma.youtubetv;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.Handler;
import android.os.Looper;
import android.text.TextUtils;
import android.util.LruCache;
import android.view.View;
import android.view.ViewGroup;
import android.widget.BaseAdapter;
import android.widget.FrameLayout;
import android.widget.GridView;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import java.io.IOException;
import java.io.InputStream;
import java.lang.ref.WeakReference;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.Collections;
import java.util.List;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

import static dev.luma.youtubetv.HomeStyle.*;

final class VideoGridAdapter extends BaseAdapter {
    private final ExecutorService images = Executors.newFixedThreadPool(3);
    private final Handler main = new Handler(Looper.getMainLooper());
    private final LruCache<String, Bitmap> bitmaps = new LruCache<String, Bitmap>(10 * 1024) {
        @Override protected int sizeOf(String key, Bitmap bitmap) {
            return Math.max(1, bitmap.getAllocationByteCount() / 1024);
        }
    };
    private final GridView grid;
    private List<YouTubeGateway.Video> videos = Collections.emptyList();

    VideoGridAdapter(GridView grid) {
        this.grid = grid;
    }

    void show(List<YouTubeGateway.Video> videos) {
        this.videos = videos;
        notifyDataSetChanged();
    }

    @Override public int getCount() { return videos.size(); }
    @Override public YouTubeGateway.Video getItem(int position) { return videos.get(position); }
    @Override public long getItemId(int position) { return position; }

    @Override public View getView(int position, View reusable, ViewGroup parent) {
        Card card = reusable == null ? new Card(parent.getContext()) : (Card) reusable;
        YouTubeGateway.Video video = getItem(position);
        card.title.setText(video.title);
        card.channel.setText(video.channel);
        card.setContentDescription(TextUtils.isEmpty(video.channel) ? video.title : video.title + "，" + video.channel);
        card.highlight(grid.hasFocus() && grid.getSelectedItemPosition() == position);
        load(card.poster, video.thumbnail);
        return card;
    }

    void updateFocus() {
        int selected = grid.hasFocus() ? grid.getSelectedItemPosition() : -1;
        for (int i = 0; i < grid.getChildCount(); i++) {
            ((Card) grid.getChildAt(i)).highlight(selected == grid.getFirstVisiblePosition() + i);
        }
    }

    void close() {
        images.shutdownNow();
        bitmaps.evictAll();
        main.removeCallbacksAndMessages(null);
    }

    private void load(ImageView image, String source) {
        if (TextUtils.equals((String) image.getTag(), source) && image.getDrawable() != null) return;
        image.setTag(source);
        image.setImageDrawable(null);
        if (source == null || !source.startsWith("https://") || images.isShutdown()) return;
        Bitmap cached = bitmaps.get(source);
        if (cached != null) {
            image.setImageBitmap(cached);
            return;
        }
        WeakReference<ImageView> target = new WeakReference<>(image);
        images.execute(() -> {
            HttpURLConnection connection = null;
            try {
                Bitmap bitmap = bitmaps.get(source);
                if (bitmap == null) {
                    connection = (HttpURLConnection) new URL(source).openConnection();
                    connection.setConnectTimeout(6500);
                    connection.setReadTimeout(6500);
                    try (InputStream stream = connection.getInputStream()) {
                        BitmapFactory.Options options = new BitmapFactory.Options();
                        options.inPreferredConfig = Bitmap.Config.RGB_565;
                        bitmap = BitmapFactory.decodeStream(stream, null, options);
                    }
                    if (bitmap == null || images.isShutdown()) return;
                    bitmaps.put(source, bitmap);
                }
                Bitmap ready = bitmap;
                main.post(() -> {
                    ImageView visible = target.get();
                    if (visible != null && source.equals(visible.getTag())) visible.setImageBitmap(ready);
                });
            } catch (IOException ignored) {
                // A missing thumbnail still leaves the video title and playback action available.
            } finally {
                if (connection != null) connection.disconnect();
            }
        });
    }

    private static final class Card extends LinearLayout {
        final ImageView poster;
        final TextView title, channel;
        final FrameLayout thumbnail;
        final GradientDrawable outline;

        Card(Context c) {
            super(c);
            setOrientation(VERTICAL);
            int margin = dp(c, 2);
            setPadding(margin, margin, margin, dp(c, 5));
            thumbnail = new FrameLayout(c) {
                @Override protected void onMeasure(int widthSpec, int heightSpec) {
                    int width = MeasureSpec.getSize(widthSpec);
                    super.onMeasure(widthSpec, MeasureSpec.makeMeasureSpec(width * 9 / 16, MeasureSpec.EXACTLY));
                }
            };
            thumbnail.setBackground(shape(c, TILE, 10));
            thumbnail.setClipToOutline(true);
            poster = new ImageView(c);
            poster.setScaleType(ImageView.ScaleType.CENTER_CROP);
            thumbnail.addView(poster, new FrameLayout.LayoutParams(-1, -1));
            addView(thumbnail, new LayoutParams(-1, -2));
            outline = shape(c, Color.TRANSPARENT, 10);
            outline.setStroke(dp(c, 3), WHITE);
            title = text(c, "", 16, WHITE, true);
            title.setLines(2);
            title.setEllipsize(TextUtils.TruncateAt.END);
            title.setGravity(android.view.Gravity.TOP);
            LayoutParams caption = new LayoutParams(-1, -2);
            caption.topMargin = dp(c, 8);
            addView(title, caption);
            channel = text(c, "", 13, GRAY, false);
            channel.setSingleLine(true);
            channel.setEllipsize(TextUtils.TruncateAt.END);
            LayoutParams byline = new LayoutParams(-1, -2);
            byline.topMargin = dp(c, 3);
            addView(channel, byline);
        }

        void highlight(boolean on) {
            thumbnail.setForeground(on ? outline : null);
        }
    }
}
