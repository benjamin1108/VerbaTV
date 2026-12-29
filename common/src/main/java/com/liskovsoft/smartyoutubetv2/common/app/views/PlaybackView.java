package com.liskovsoft.smartyoutubetv2.common.app.views;

import com.liskovsoft.smartyoutubetv2.common.app.models.playback.manager.PlayerManager;
import com.liskovsoft.mediaserviceinterfaces.data.MediaItemFormatInfo;

public interface PlaybackView extends PlayerManager {
    // Previews do not translate. Only the full player opts in.
    default void setCaptionSource(String videoId, MediaItemFormatInfo info) {}
    void showProgressBar(boolean show);
}
