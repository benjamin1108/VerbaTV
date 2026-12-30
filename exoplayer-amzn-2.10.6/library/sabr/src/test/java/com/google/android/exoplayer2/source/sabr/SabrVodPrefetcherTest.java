package com.google.android.exoplayer2.source.sabr;

import static org.junit.Assert.*;
import static org.mockito.Mockito.mock;
import static org.mockito.Mockito.when;

import androidx.test.ext.junit.runners.AndroidJUnit4;
import com.google.android.exoplayer2.C;
import com.google.android.exoplayer2.Format;
import com.google.android.exoplayer2.source.TrackGroup;
import com.google.android.exoplayer2.source.chunk.MediaChunkIterator;
import com.google.android.exoplayer2.source.sabr.protos.misc.FormatId;
import com.google.android.exoplayer2.source.sabr.protos.videostreaming.MediaHeader;
import com.google.android.exoplayer2.source.sabr.protos.videostreaming.TimeRange;
import com.google.android.exoplayer2.trackselection.AdaptiveTrackSelection;
import com.google.android.exoplayer2.trackselection.TrackSelection;
import com.google.android.exoplayer2.upstream.BandwidthMeter;
import com.google.android.exoplayer2.util.MimeTypes;
import java.io.IOException;
import java.util.Arrays;
import java.util.Collections;
import org.junit.Test;
import org.junit.runner.RunWith;

@RunWith(AndroidJUnit4.class)
public final class SabrVodPrefetcherTest {
    @Test public void explicitAndAutomaticLimits() {
        assertEquals(1, SabrVodPrefetcher.connections(1, 100_000_000));
        assertEquals(8, SabrVodPrefetcher.connections(20, 100_000_000));
        assertEquals(1, SabrVodPrefetcher.connections(0, Format.NO_VALUE));
        assertEquals(2, SabrVodPrefetcher.connections(0, 3_000_000));
        assertEquals(3, SabrVodPrefetcher.connections(0, 26_000_000));
        assertEquals(5, SabrVodPrefetcher.connections(0, 80_000_000));
    }

    @Test public void reserveBandwidthForImmediatePlayback() {
        assertEquals(3, SabrVodPrefetcher.activeLimit(8, 0));
        assertEquals(5, SabrVodPrefetcher.activeLimit(8, 5_000_000));
        assertEquals(8, SabrVodPrefetcher.activeLimit(8, 11_000_000));
        assertEquals(2, SabrVodPrefetcher.activeLimit(2, 15_000_000));
    }

    @Test public void requireSameFormatAndContinuousSequenceAndTime() {
        MediaHeader last = SabrVodPrefetcher.normalize(MediaHeader.newBuilder()
                .setFormatId(FormatId.newBuilder().setItag(401)).setSequenceNumber(12)
                .setTimeRange(TimeRange.newBuilder().setTimescale(90_000)
                        .setStartTicks(90_000).setDurationTicks(270_000)).build());
        assertNotNull(last);
        assertEquals(1000, last.getStartMs());
        assertEquals(3000, last.getDurationMs());
        MediaHeader next = last.toBuilder().setStartMs(4001).setSequenceNumber(13).build();
        assertTrue(SabrVodPrefetcher.follows(last, next));
        assertFalse(SabrVodPrefetcher.follows(last, next.toBuilder().setSequenceNumber(14).build()));
        assertFalse(SabrVodPrefetcher.follows(last, next.toBuilder().setStartMs(4500).build()));
        assertFalse(SabrVodPrefetcher.follows(last, next.toBuilder()
                .setFormatId(FormatId.newBuilder().setItag(400)).build()));
        assertNull(SabrVodPrefetcher.normalize(next.toBuilder().setIsInitSeg(true).build()));
        assertNull(SabrVodPrefetcher.normalize(next.toBuilder().clearSequenceNumber().build()));
    }

    @Test public void preservesFragmentedBytesAndEndOfInput() throws IOException {
        int page = SabrVodPrefetcher.Pipe.PAGE;
        SabrVodPrefetcher.Pipe pipe = new SabrVodPrefetcher.Pipe(3 * page);
        byte[] data = new byte[page + 37];
        for (int i = 0; i < data.length; i++) data[i] = (byte) i;
        pipe.write(data, 0, 511);
        pipe.write(data, 511, data.length - 511);
        pipe.finish();
        assertArrayEquals(Arrays.copyOf(data, page), pipe.take());
        assertArrayEquals(Arrays.copyOfRange(data, page, data.length), pipe.take());
        assertEquals(0, pipe.take().length);
        assertEquals(data.length, pipe.bytes);
    }

    @Test public void interruptedDownloadsCannotLookLikeEof() throws IOException {
        for (boolean cancelled : new boolean[]{true, false}) {
            SabrVodPrefetcher.Pipe pipe = new SabrVodPrefetcher.Pipe(1);
            pipe.cancelled = cancelled;
            pipe.failed = !cancelled;
            try {
                pipe.take();
                fail("Expected IOException");
            } catch (IOException expected) {
                assertNotNull(expected.getMessage());
            }
        }
    }

    @Test public void lowerBeforeStallingAndRecoverOnceBufferIsStable() {
        BandwidthMeter meter = mock(BandwidthMeter.class);
        TrackGroup group = new TrackGroup(video(720, 2_000_000), video(1440, 12_000_000), video(2160, 26_000_000));
        TrackSelection selection = new AdaptiveTrackSelection.Factory(5_000, 11_000, 25_000, 0.84f)
                .createTrackSelections(new TrackSelection.Definition[]{
                        new TrackSelection.Definition(group, 0, 1, 2)}, meter)[0];
        when(meter.getBitrateEstimate()).thenReturn(50_000_000L);
        assertEquals(2160, height(selection, 0));
        when(meter.getBitrateEstimate()).thenReturn(4_000_000L);
        assertEquals(2160, height(selection, 12));
        assertEquals(720, height(selection, 3));
        when(meter.getBitrateEstimate()).thenReturn(50_000_000L);
        assertEquals(720, height(selection, 3));
        assertEquals(2160, height(selection, 6));
        when(meter.getBitrateEstimate()).thenReturn(28_000_000L);
        assertEquals(1440, height(selection, 6));
    }

    private static int height(TrackSelection selection, int bufferSeconds) {
        selection.updateSelectedTrack(0, bufferSeconds * 1_000_000L, C.TIME_UNSET, Collections.emptyList(),
                new MediaChunkIterator[]{MediaChunkIterator.EMPTY, MediaChunkIterator.EMPTY, MediaChunkIterator.EMPTY});
        return selection.getSelectedFormat().height;
    }

    private static Format video(int height, int bitrate) {
        return Format.createVideoSampleFormat(null, MimeTypes.VIDEO_H264, null, bitrate, Format.NO_VALUE,
                height * 16 / 9, height, 60, null, null);
    }
}
