package dev.luma.youtubetv;

import java.util.Arrays;
import static dev.luma.youtubetv.CaptionPatchChecks.*;

/** Reordering is only safe when each explicit amount remains bound to the same unit in one cue. */
public final class CaptionQuantityChecks {
    private static void accept(String en,String candidate) {
        check(CaptionReview.validate(new CaptionCue(0,5000,en),"原稿待校",candidate)!=null,
                "rejected equivalent measurements: "+candidate);
    }
    private static void reject(String en,String candidate) {
        check(CaptionReview.validate(new CaptionCue(0,5000,en),"原稿待校",candidate)==null,
                "unsafe quantity change: "+candidate);
    }
    public static void main(String[] args)throws Exception {
        accept("a 250 ms sample at 44.1 kHz","以44.1千赫兹采集250毫秒");
        accept("7 kilometers with 3 kilograms","负重３公斤走了７公里");
        accept("a 24 FPS clip on a 120 Hz display","在120赫兹屏幕上显示24帧/秒的片段");
        accept("a 24 FPS clip on a 120 Hz display","在120 Hz屏幕上显示每秒24帧的片段");
        accept("a 6 MB file at 20 Mbps","以20Mbps传输6MB文件");
        reject("a 250 ms sample at 44.1 kHz","以250千赫兹采集44.1毫秒");
        reject("a 24 FPS clip on a 120 Hz display","在24赫兹屏幕上显示120帧/秒的片段");
        reject("a 24 FPS clip on a 120 Hz display","120赫兹下的25帧/秒");
        reject("a 24 FPS clip on a 120 Hz display","120赫兹和24");
        reject("a 24 FPS clip on a 120 Hz display","120赫兹和24帧/秒，再加24帧/秒");
        reject("a 24 FPS clip on a 120 Hz display","120千赫兹，24帧/秒");
        reject("a 6 MB file at 20 Mbps","以20Mbps传输6Mb文件");
        reject("a 6 MB file at 20 Mbps","以20Mbps传输6GB文件");
        reject("7 km, then 9 km","先9公里，再7公里");
        reject("12 hours, 7 hours and 3 kilograms","3公斤，7小时和12小时");
        reject("two samples at 24 and 120","分别是120和24");
        reject("from 90 to 220 volts","从220到90伏");
        reject("30 ms went to 50 Hz","从50赫兹变为30毫秒");
        reject("2 kg on May 12","12公斤，在5月2日");
        reject("12% at 7 km","7公里有12%");
        reject("7 km at 3 kg","负重-3公斤走了7公里");
        reject("7 km at 3 kg","负重3公斤走了7公里，另加4");
        reject("2 GB at 25 MHz","25赫兹下2 GB");
        String[] d={"信号输入测试","在显示屏上播放"};
        CaptionPatch a=CaptionPatch.create(Arrays.asList(new CaptionCue(0,2000,"We tested the signal"),
                new CaptionCue(2000,4500,"at 50 frames per second via a 100 hertz input.")),d,ZH,null,null);
        check(a.validate(doc(a.version,"[1,\"alignment\",\"通过100赫兹输入播放50帧/秒的视频。\"]")).count==1,
                "valid patch blocked");
        CaptionPatchChecks.reject(()->a.validate(doc(a.version,
                "[0,\"alignment\",\"我们测试了100赫兹输入，\"],[1,\"meaning\",\"播放50帧/秒的画面。\"]")),
                "numeric transfer to a different ID");
        System.out.println("Distinct unit reordering, swapped values, ranges, units, missing quantities and cue identity passed.");
    }
}
