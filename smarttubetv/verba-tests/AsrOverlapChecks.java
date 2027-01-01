package dev.luma.youtubetv;

import org.json.*;
import java.util.*;

/** Overlap is evidence only when clocks and a rolling window bind the repeated words. */
public final class AsrOverlapChecks {
    static EnglishCaptions.Result run(String input, boolean automatic) throws Exception {
        return CaptionRhythm.prepare(new EnglishCaptions.Result(EnglishCaptions.parse(input,automatic),
                automatic?"asr":"manual",""));
    }
    static void expect(String input,String words) throws Exception { AsrReplayChecks.expect(run(input,true), words); }
    static JSONObject row(int start, int win, String... text) throws Exception {
        JSONArray parts=new JSONArray();
        for(String s:text) {
            String[] t=s.split(":",2);
            parts.put(new JSONObject().put("utf8",t[1]).put("tOffsetMs",Integer.parseInt(t[0])));
        }
        return new JSONObject().put("tStartMs",start).put("dDurationMs",2200).put("wWinId",win).put("segs",parts);
    }
    static String json(JSONObject... source) throws Exception {
        return new JSONObject().put("events",new JSONArray(Arrays.asList(source))).toString();
    }
    public static void main(String[] args)throws Exception {
        String body="WEBVTT\n\n00:00:00.000 --> 00:00:02.000\n \nWe<00:00:00.240> saw<00:00:00.450> the"
                +"<00:00:00.780> old<00:00:01.120> red<00:00:01.540> bridge\n\n";
        String hold="00:00:02.000 --> 00:00:02.010\nWe saw the old red bridge\n \n\n";
        String next="00:00:02.010 --> 00:00:03.300\nold red bridge\nin<00:00:02.300> the<00:00:02.750> rain.";
        expect(body+hold+next,"We saw the old red bridge in the rain.");
        expect(body+hold+next.replace("old red bridge","red bridge again"),"We saw the old red bridge red bridge again in the rain.");
        expect(body+hold+next.replace("old red bridge","new red bridge"),"We saw the old red bridge new red bridge in the rain.");
        expect(body+hold+next.replace("old red bridge",">> old red bridge"),"We saw the old red bridge >> old red bridge in the rain.");
        expect(body+hold+next.replace("02.010","02.400"),"We saw the old red bridge old red bridge in the rain.");
        expect(body+hold+next.replace("old red bridge","old<00:00:02.100> red bridge"),"We saw the old red bridge old red bridge in the rain.");
        expect(body+next,"We saw the old red bridge old red bridge in the rain.");
        // The second update contains multiple words at the first known old clock.
        JSONObject a=row(0,3,"0:Look","420: at","700: the","1100: water");
        JSONObject b=row(420,3,"0:at the water","1050: now.");
        expect(json(a,b),"Look at the water now.");
        expect(json(a,row(2200,3,"0:at the water","1050: now.")),"Look at the water at the water now.");
        expect(json(a,row(420,4,"0:at the water","1050: now.")),"Look at at the water the water now.");
        expect(json(a,row(420,3,"0:at the water","250: now.")),"Look at at the water now. the water");
        expect(json(a,row(420,3,"0:at the lake","1050: now.")),"Look at at the lake the water now.");
        expect(json(a,row(420,3,"0:at the water now.")),"Look at at the water now. the water");
        expect(json(a,row(420,3,"0:>> at the water","1050: now.")),"Look at >> at the water the water now.");
        // Repeated phrase with a deliberately ambiguous border. Use the longest fully anchored suffix.
        JSONObject x=row(0,9,"0:Go","300: to","500: sea","700: to","900: sea");
        expect(json(x,row(300,9,"0:to sea to sea","1200: today.")),"Go to sea to sea today.");
        expect(json(x,row(700,9,"0:to sea","1200: today.")),"Go to sea to sea today.");
        String manual=AsrReplayChecks.words(run(json(a,b),false));
        if(!manual.contains("at the water at the water"))throw new AssertionError("Authored captions changed");
        System.out.println("Bounded longest rolling suffix, independent clocks, window changes and new words passed.");
    }
}
