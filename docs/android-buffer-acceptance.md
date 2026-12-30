# Android VOD refill acceptance, frozen before changing playback

Baseline is the signed 0.3.6 (2506). Exercise the real app via VIEW, a non-music lecture
(nykOeWgQcHM), and a controlled, locally generated audio/video DASH stream. Keep network
and synthetic results separate. No interaction with active household TVs. Do not log URLs,
headers, credentials or subtitle content.

* Record monotonic time, playback position, speed, play intent, loading, states and seek
  boundaries. Compare the player's reported buffered time and refill cursor with each
  primary queue's contiguous unread sample timestamps. Use the shorter audio/video span.
  Report the timestamp gap tolerance, sampling interval and limits of this estimate.
* Correlate starts/completions/errors, first byte, payload bytes, elapsed time, media
  gained, throughput, codec/bitrate, selection reason, HTTP status/retries, stop/continue
  decisions, memory limits and network stalls. Check for holds on healthy links and
  distinguish them from server stalls, decoder freezes and AI translation contention.
* Reproduce a specific failure before changing decisions. A completed response with less
  media than requested must not indefinitely postpone the next refill. A fast track
  must not hide a starved one. Preserve byte ceilings, explicit quality, live edge, EOS,
  resets and back seeks. Do not change subtitle behavior or settings.
* Run at least 30 minutes of playback in real time, plus multiple seeks. Include a normal
  network and controlled delivery interruptions with sufficient capacity after recovery.
  Require automatic refill after low water, no sustained clock freeze, no unrequested
  reload, no fatal error, no new startup/seek/playback regression. No unforced stalls
  on the normal link or on bounded pauses shorter than the available playable buffer.
  Count any stall including deliberately exhausted buffers. Report duration, buffer
  distribution, startup, seek latency and device/API separately. Keep original tests.
* Check low memory and Android 9 compatibility. Verify signed APKs, release and installed
  versions only after the gate passes. Never erase settings or interrupt viewing.

## Additional cross-border VOD criteria

The fixed 14 s build remains a comparison only. Freeze its traces and the original failures.
Repeat the full gate for the adaptive candidate. Given memory headroom, start the next request
within one second of dropping below the safe high watermark. Respond to either track's slow
batches and low delivered throughput. Keep only bounded per-player observations, forget old
tail events, ignore late completions across a seek and preserve the existing byte budget.
Do not let an isolated quick response erase a preceding latency spike. Compare sustained
healthy delivery, delayed first bytes, no progress during brief outages, and resumed delivery.
Do not count wall time without corresponding media clock advance as playback.
