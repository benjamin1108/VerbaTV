# VOD regression

Use isolated emulators. Build the regular signed variant for online playback. For controlled
delivery, run `bash smarttubetv/verba-tests/buffer/fixture.sh` from the project root. The
temporary build adds a fixed loopback-only DASH test activity using the app's renderer and
load control. Keep it off physical devices. Do not distribute the fixture.

Run the following from a fresh directory, setting BUFFER_TESTS to this directory of scripts.

```sh
ffmpeg -nostdin -f lavfi -i 'testsrc2=size=320x180:rate=10' \
  -f lavfi -i 'anullsrc=channel_layout=stereo:sample_rate=48000' \
  -t 2700 -pix_fmt yuv420p -c:v libx264 -threads 3 -preset ultrafast \
  -g 50 -keyint_min 50 -sc_threshold 0 -b:v 520k -c:a aac -b:a 64k \
  -f dash -seg_duration 5 -use_template 1 -use_timeline 1 stream.mpd
python3 "$BUFFER_TESTS/network.py"
```

Install the relevant APK on a test emulator. Set ANDROID_SERIAL explicitly. Before launching
the app, enable diagnostic logs and capture only the numeric trace. On a second terminal
run the indicated entry point.

```sh
adb shell setprop log.tag.VerbaFlow DEBUG
adb shell am force-stop dev.luma.verba.smarttv
adb logcat -T 1 -v threadtime VerbaFlow:I '*:S' > session.log
```

For synthetic playback, forward the test server and start the temporary activity. After a
30-minute run, repeat the start command with `--ei pos 121000` and `--ei pos 301000` in
turn, waiting for normal playback after each.

```sh
adb reverse tcp:19377 tcp:19377
adb shell am start -W -n dev.luma.verba.smarttv/dev.luma.probe.ControlledPlayback
```

For the online lecture, use the normal APK and player. Exercise remote fast-forward and
rewind with key codes 90 and 89 after the uninterrupted run.

```sh
adb shell am start -W -a android.intent.action.VIEW \
  -d 'https://www.youtube.com/watch?v=nykOeWgQcHM' -p dev.luma.verba.smarttv
```

Stop logcat and analyze one session per file. Confirm recovery and first frame by observation,
and check the app's crash buffer separately. Set the tag back to INFO and stop the test app
after capture. The opt-in flag is read once at class initialization.

```sh
python3 "$BUFFER_TESTS/report.py" session.log --gate
adb shell setprop log.tag.VerbaFlow INFO
adb shell am force-stop dev.luma.verba.smarttv
```
