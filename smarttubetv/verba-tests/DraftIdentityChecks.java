package dev.luma.youtubetv;

import org.json.JSONArray;
import java.io.File;
import java.nio.file.Files;
import java.util.*;
import static dev.luma.youtubetv.AsrReplayChecks.*;

public final class DraftIdentityChecks {
    private static List<CaptionCue> source(String text)throws Exception {
        return CaptionRhythm.prepare(new EnglishCaptions.Result(EnglishCaptions.parse(text,true),"asr","")).cues;
    }
    private static void timedTail()throws Exception {
        String body="WEBVTT\n\n00:00:01.000 --> 00:00:13.000\n"
                +"We<00:00:01.400> waited<00:00:01.760> a<00:00:02.000> whole<00:00:02.230> week."
                +"<00:00:11.040> Then<00:00:11.520> left.";
        List<CaptionCue> result=source(body);
        check(result.size()==2 && result.get(0).text.equals("We waited a whole week.") &&
                result.get(0).startMs==1000 && result.get(0).endMs==11040 && result.get(1).startMs==11040,
                "A single timed tail should not solicit a full second translation");
        for(String phrase:new String[]{">> Ready.", "Yes!", "No.", "one."}){
            String other=body.replace("week.",phrase);
            if(phrase.equals("one."))other=other.replace("whole","whole.");
            List<CaptionCue> controls=source(other);
            check(controls.stream().anyMatch(q->q.startMs==2230 && q.text.equals(phrase)),"independent answer "+phrase);
        }
        // The last word in a provider event has an explicit start as well, even
        // though only the window end is available on the right.
        String last="WEBVTT\n\n00:00.000 --> 00:09.000\nThese<00:00.230> worked"
                +"<00:00.720> better<00:00.970> than<00:01.230> they<00:01.560> should<00:01.650> have\n\n"
                +"00:09.010 --> 00:10.000\nWow!";
        List<CaptionCue> joined=source(last);
        check(joined.size()==2&&joined.get(0).text.endsWith("should have")&&joined.get(0).endMs==9000
                &&joined.get(1).startMs==9010,"terminal clock split an auxiliary from its phrase");
        String json=AsrOverlapChecks.json(AsrOverlapChecks.row(0,3,"0:This","310: could","520: work.")
                .put("dDurationMs",7500));
        check(source(json).size()==1&&source(json).get(0).text.equals("This could work."),"JSON timing lost");
        check(source(last.replace("> have","> Yes!")).stream().anyMatch(q->q.text.equals("Yes!")),
                "a real reply is not a tail");
        List<CaptionCue> outside=prepare("asr",c(0,1230,"To the very"),c(1230,8740,"end."),c(8740,9100,"Go.")).cues;
        check(outside.stream().anyMatch(q->q.startMs==1230 && q.text.equals("end.")),"missing shared word clock");
    }

    private static void invalidDraft(File root)throws Exception {
        BitSet wanted=new BitSet();wanted.set(0,6);
        List<String> received=new ArrayList<>();
        TranslationService.Rows rows=new TranslationService.Rows(wanted,(id,text)->received.add(id+"="+text));
        rows.feed("{\"cues\":[[0,\"。\"],[1,\"[music]\"],[2,\"好。\"],[3,\"…\"],[4,\"200\"],[5,\"A\"]]}");
        check(received.equals(Arrays.asList("2=好。","4=200","5=A")) && rows.missing.cardinality()==3,
                "Punctuation or a sound label cannot count as translated speech");
        File dir=Files.createTempDirectory(root.toPath(),"identity-cache-").toFile();
        List<CaptionCue> track=Arrays.asList(c(0,1800,"The last"),c(1800,4700,"part."));
        CaptionCache cache=CaptionCache.open(dir,"p","asr",CaptionPatchChecks.settings("a"),track);
        check(cache.append(0,"最后") && cache.append(1,"一部分"),"write");
        File data=Objects.requireNonNull(dir.listFiles())[0];
        List<String> lines=Files.readAllLines(data.toPath());
        for(int i=0;i<lines.size();i++)if(lines.get(i).contains("一部分")){
            JSONArray bad=new JSONArray(lines.get(i));
            bad.put(2,"。");
            lines.set(i,bad.toString());
        }
        Files.write(data.toPath(),lines);
        String[] read=cache.read(2);
        check("最后".equals(read[0]) && read[1]==null,"only request the unreadable stored cue");
    }
    public static void main(String[] args)throws Exception {
        if(args.length==1||"tail".equals(args[1]))timedTail();
        if(args.length==1||"blank".equals(args[1]))invalidDraft(new File(args[0]));
        System.out.println("ASR long terminal holds, genuine short turns, blank drafts and selective cache repair passed.");
    }
}
