package dev.luma.youtubetv;

import android.app.Activity;
import android.app.AlertDialog;
import java.io.IOException;
import java.util.ArrayList;
import java.util.List;
import java.util.concurrent.Executor;

final class ChannelPicker {
    interface Selection { void select(String id, String name); }
    private final Activity activity;
    private final SubscriptionChannels channels;
    private final Executor io;
    private final Selection selection;
    private AlertDialog visible;
    private final List<SubscriptionChannels.Channel> items = new ArrayList<>();

    ChannelPicker(Activity activity, SubscriptionChannels channels, Executor io, Selection selection) {
        this.activity = activity;
        this.channels = channels;
        this.io = io;
        this.selection = selection;
    }

    void show() {
        items.clear();
        load("");
    }

    void dismiss() {
        if (visible != null) visible.dismiss();
        visible = null;
    }

    private AlertDialog.Builder dialog() {
        return new AlertDialog.Builder(activity, android.R.style.Theme_Material_Dialog_Alert).setTitle("订阅频道");
    }

    private void load(String cursor) {
        dismiss();
        AlertDialog waiting = dialog().setMessage("正在读取频道…").setNegativeButton("取消", null).show();
        visible = waiting;
        io.execute(() -> {
            try {
                SubscriptionChannels.Directory result = channels.list(cursor);
                activity.runOnUiThread(() -> {
                    if (!waiting.isShowing() || activity.isDestroyed()) return;
                    waiting.dismiss();
                    items.addAll(result.channels);
                    if (items.isEmpty() && result.next.isEmpty()) {
                        visible = dialog().setMessage("这个账号暂无订阅频道。").setPositiveButton("返回", null).show();
                        return;
                    }
                    List<String> labels = new ArrayList<>();
                    labels.add("全部订阅动态");
                    for (SubscriptionChannels.Channel channel : items) labels.add(channel.name);
                    if (!result.next.isEmpty() && !result.next.equals(cursor)) labels.add("加载更多频道");
                    visible = dialog().setItems(labels.toArray(new String[0]), (d, index) -> {
                        if (index == 0) selection.select("", "");
                        else if (index > items.size()) load(result.next);
                        else {
                            SubscriptionChannels.Channel item = items.get(index - 1);
                            selection.select(item.id, item.name);
                        }
                    }).setNegativeButton("返回", null).show();
                });
            } catch (IOException e) {
                activity.runOnUiThread(() -> {
                    if (!waiting.isShowing() || activity.isDestroyed()) return;
                    waiting.dismiss();
                    visible = dialog().setMessage(e.getMessage()).setNegativeButton("返回", null)
                            .setPositiveButton("重试", (d, which) -> load(cursor)).show();
                });
            }
        });
    }
}
