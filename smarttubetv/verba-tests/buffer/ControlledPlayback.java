package dev.luma.probe;

import android.app.Activity;
import android.os.Bundle;
import android.net.Uri;
import android.view.SurfaceView;
import android.content.Intent;
import android.view.WindowManager;
import com.google.android.exoplayer2.*;
import com.google.android.exoplayer2.trackselection.DefaultTrackSelector;
import com.google.android.exoplayer2.source.dash.DashMediaSource;
import com.google.android.exoplayer2.upstream.DefaultHttpDataSourceFactory;
import com.liskovsoft.smartyoutubetv2.common.exoplayer.other.ExoPlayerInitializer;

public class ControlledPlayback extends Activity {
  SimpleExoPlayer player;
  @Override protected void onCreate(Bundle b) {
    super.onCreate(b);
    getWindow().addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON);
    SurfaceView s = new SurfaceView(this);
    setContentView(s);
    player = new ExoPlayerInitializer(this).createPlayer(this,new DefaultRenderersFactory(this),new DefaultTrackSelector());
    player.setVideoSurfaceView(s);
    player.setPlayWhenReady(true);
    player.prepare(new DashMediaSource.Factory(new DefaultHttpDataSourceFactory("VerbaTest"))
       .createMediaSource(Uri.parse("http://127.0.0.1:19377/stream.mpd")));
  }
  @Override protected void onNewIntent(Intent i) {
    super.onNewIntent(i);
    if (i.hasExtra("pos")) player.seekTo(i.getIntExtra("pos",0));
  }
  @Override protected void onDestroy() {
    if (player!=null) player.release();
    super.onDestroy();
  }
}
