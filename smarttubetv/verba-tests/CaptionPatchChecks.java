package dev.luma.youtubetv;

import java.io.File;
import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.*;
import org.json.JSONArray;
import org.json.JSONObject;

public final class CaptionPatchChecks {
    static final String ZH="简体中文";
    static final String[] BASE={"我们邀请了顾问","我们请来了工程师安","我们请来了工程师安来核实结果","只有24帧","没有出售","好了","好了","这是一条字幕","这是最后一行"};
    static final String[] TEXT={"To be sure,","we brought in our engineer Ann","to validate the result.","Only 24 frames.","We did not sell.","Good.","Good.","This is a caption.","This is the last line."};
    static List<CaptionCue> track() {
        List<CaptionCue> c=new ArrayList<>();
        for(int i=0;i<TEXT.length;i++) c.add(new CaptionCue(3000*i,3000*i+2600,TEXT[i],i*3,i*3+2,false,true,null,null));
        return c;
    }
    static TranslationSettings settings(String model) {
        return new TranslationSettings("https://example.test/v1","unit-secret",model,ZH,TranslationSettings.BILINGUAL,true);
    }
    static void check(boolean ok,String why) { if (!ok) throw new AssertionError(why); }
    interface Attempt { void go() throws Exception; }
    static void reject(Attempt a,String why) throws Exception {
        try { a.go(); throw new AssertionError("accepted "+why); } catch (IOException expected) {}
    }
    static String doc(String version,String edits) {
        return "{\"version\":\""+version+"\",\"edits\":["+edits+"]}";
    }
    static String valid(CaptionPatch p) { return doc(p.version,"[0,\"alignment\",\"为确保万无一失，\"],[2,\"repeat\",\"来核实结果\"]"); }
    private static void repeatedPredicate()throws Exception {
        List<CaptionCue> pieces=new ArrayList<>(track());
        pieces.set(0,new CaptionCue(0,2000,"We'll explain it first, then explain"));
        pieces.set(1,new CaptionCue(2000,4050,"it after the break."));
        String[] d=BASE.clone();
        d[0]="我们先解释一次，休息后"; d[1]="再解释一遍";
        CaptionPatch before=CaptionPatch.create(pieces,d,ZH,"Talk","Channel");
        reject(()->before.validate(doc(before.version,"[0,\"alignment\",\"我们先解释一次，然后解释\"]")),
                "a third predicate introduced by rewriting only the first half");
        check(before.validate(doc(before.version,"[0,\"alignment\",\"我们先解释一次，然后解释\"],"
                +"[1,\"alignment\",\"下半场的内容\"]")).count==2,"a complete redistribution with two occurrences");
        pieces.set(1,new CaptionCue(2000,4050,"explain it after the break."));
        CaptionPatch emphasis=CaptionPatch.create(pieces,d,ZH,"Talk","Channel");
        check(emphasis.validate(doc(emphasis.version,"[0,\"meaning\",\"先解释，然后解释\"]")).count==1,
                "source actually repeats the predicate a third time");
        pieces.set(1,new CaptionCue(2000,4050,">> Please repeat."));
        CaptionPatch reply=CaptionPatch.create(pieces,d,ZH,"Talk","Channel");
        check(reply.validate(doc(reply.version,"[0,\"alignment\",\"先解释，然后解释\"]")).count==1,
                "overlap across a new speaker is not proof of a replay");
    }
    public static void main(String[] args)throws Exception {
        repeatedPredicate();
        CaptionAudit.Exchange usage=new CaptionAudit.Exchange();
        usage.recordUsage(new JSONObject("{\"usage\":{\"prompt_tokens\":48,\"completion_tokens\":16,"
                +"\"prompt_tokens_details\":{\"cached_tokens\":32,\"headers\":\"secret\"},"
                +"\"completion_tokens_details\":{\"reasoning_tokens\":11,\"content\":\"private\"},"
                +"\"extra_text\":\"hidden\"}}"));
        check(usage.usage.optLong("reasoning_tokens",-1)==11 && usage.usage.getInt("completion_tokens")==16
                && usage.usage.getJSONObject("prompt_tokens_details").getInt("cached_tokens")==32
                && usage.usage.length()==4 && !usage.usage.toString().contains("secret")
                && !usage.usage.toString().contains("private"),"usage should retain counters only");
        List<CaptionCue> cues=track();
        String[] drafts=BASE.clone();
        CaptionPatch p=CaptionPatch.create(cues,drafts,ZH,"Dialogue","Lab");
        String v=p.version;
        check(p.input.contains(v) && p.input.contains("Lab") && !p.input.contains("unit-secret"),"version and context");
        for(int i=0;i<BASE.length;i++) check(p.input.contains(BASE[i]) && p.input.contains(TEXT[i]),"missing bilingual input "+i);
        // An apparently plausible rewrite can still transfer a fact to the following cue.
        // Require a source/draft mismatch to be visible to the model, not just checked afterward.
        String[] swapped=BASE.clone();
        swapped[3]="只有几帧";swapped[4]="这24帧没有出售";
        CaptionPatch mismatch=CaptionPatch.create(cues,swapped,ZH,"Dialogue","Lab");
        check(mismatch.input.contains("digit_mismatch") && mismatch.input.contains("24") &&
                mismatch.input.contains("adjacent_overlap"),"audit should localize factual and adjacent risks");
        reject(()->mismatch.validate(doc(mismatch.version,"[3,\"alignment\",\"帧数很少\"],[4,\"alignment\",\"这24帧没有售出\"]")),
                "moving an immutable fact to an adjacent subtitle must reject the entire patch");
        check(!p.input.contains("digit_mismatch"),"matching numeric facts flagged as inconsistent");
        String[] changed=BASE.clone(); changed[7]="不同的初稿";
        check(!v.equals(CaptionPatch.create(cues,changed,ZH,"Dialogue","Lab").version),"draft binding");
        check(!v.equals(CaptionPatch.create(cues,drafts,"日本語","Dialogue","Lab").version),"language binding");
        List<CaptionCue> other=track(); other.set(0,new CaptionCue(100,2600,TEXT[0]));
        check(!v.equals(CaptionPatch.create(other,drafts,ZH,"Dialogue","Lab").version),"timing binding");
        check(!v.equals(CaptionPatch.create(cues,drafts,ZH,"Dialogue","Another lab").version),"title binding");
        changed[1]=null;
        reject(()->CaptionPatch.create(cues,changed,ZH,"Dialogue","Lab"),"partial draft");
        reject(()->CaptionPatch.create(cues,new String[1],ZH,"Dialogue","Lab"),"wrong draft count");
        reject(()->CaptionPatch.create(cues,drafts,ZH,"Dialogue","Lab",80),"oversized snapshot");
        CaptionPatch.Result r=p.validate(valid(p)), repeat=p.validate(valid(p)), empty=p.validate(doc(v,""));
        check(r.count==2&&repeat.count==2&&empty.count==0,"sparse and no-op");
        check(p.validate(doc(v,"[1,\"term\",\"我们请来了工程师安\"]")).count==0,"identity patch");
        for(int i=0;i<BASE.length;i++){
            String expected=i==0?"为确保万无一失，":i==2?"来核实结果":BASE[i];
            check(expected.equals(r.text(i,drafts)) && expected.equals(repeat.text(i,drafts)),"idempotent");
            check(empty.text(i,drafts)==drafts[i],"empty diff rewrote text");
            if(i!=0&&i!=2)check(r.text(i,drafts)==drafts[i],"untouched draft copied");
        }
        check(r.text(5,drafts).equals(r.text(6,drafts)),"true repeat lost");
        String safe="[0,\"alignment\",\"为确保万无一失，\"]";
        for(String row:new String[]{
                "[0,\"repeat\",\"第二个版本\"]","[-1,\"term\",\"甲\"]","[9,\"term\",\"甲\"]",
                "[3.0,\"term\",\"24帧\"]","[\"3\",\"term\",\"24帧\"]","[1,\"term\",null]","[2,\"term\",\"\"]",
                "[1,\"term\",\"[music]\"]","[1,\"term\",\"一个|两个\"]","[1,\"term\",\"=\"]","[1,\"term\",\"\\n换行\"]",
                "[1,\"merge\",\"合并了\"]","[1,\"term\",\"hello world\"]","[3,\"meaning\",\"只剩25帧\"]",
                "[4,\"meaning\",\"已经出售了\"]","[3,\"meaning\",\"18\",42]",
                "[8,\"alignment\",\"这是一条字幕\"]","[8,\"repeat\",\"这是一条字幕，大家好\"]"})
            reject(()->p.validate(doc(v,safe+","+row)),row);
        for(String raw:new String[]{valid(p).replace(v,"deadbeef"),"{}","null","[]",valid(p)+"suffix",
                valid(p).substring(0,valid(p).length()-1),doc(v,safe).replace("]}", "],\"at\":1}"),
                doc(v,safe).replace("}",",\"edits\":[]}"),doc(v,"[2,\"repeat\",\"来核实结果\"],"+safe),
                doc(v,safe+",[1,\"meaning\",\"一\"],[2,\"term\",\"二\"],[3,\"missing\",\"24\"]")})
            reject(()->p.validate(raw),"bad envelope");
        check(Arrays.equals(drafts,BASE),"partial or failed edit modified inputs");
        CaptionWindow window=new CaptionWindow(cues);
        CaptionReview.Group[] unreviewed=new CaptionReview.Group[BASE.length];
        BitSet flags=new BitSet();
        CaptionWindow.Line a=window.at(200,0,0,drafts,flags,unreviewed,flags,1,null);
        CaptionPatch.Screens screens=new CaptionPatch.Screens();
        check(screens.present(a,null,drafts,false)==a,"unmodified screen");
        check(screens.present(window.at(500,0,0,drafts,flags,unreviewed,flags,1,null),r,drafts,false)==a,"active line changed");
        check(screens.present(window.at(500,0,0,drafts,flags,unreviewed,flags,1,null),r,drafts,false)==a,"pause changed");
        CaptionWindow.Line c=screens.present(window.at(6200,2,2,drafts,flags,unreviewed,flags,1,null),r,drafts,false);
        check(c.text.equals("来核实结果") && c.cue==cues.get(2) && c.reviewed,"wrong new screen or clock");
        check(screens.present(window.at(5990,-1,1,drafts,flags,unreviewed,flags,1,null),r,drafts,false)==null,"stale screen");
        CaptionWindow.Line back=screens.present(window.at(200,0,0,drafts,flags,unreviewed,flags,1,null),r,drafts,true);
        check(back.cached && back.text.equals("为确保万无一失，") && back.cue.startMs==0 && back.cue.endMs==2600,"seek replay");
        // Reading an old clause and the second half of a newly rebalanced pair
        // can repeat or lose a fact, even though neither screen flickers in place.
        String[] paired=BASE.clone();
        paired[0]="先用12个盒子装好，再用30个箱子";paired[1]="做最后检查";
        List<CaptionCue> pairedCues=new ArrayList<>(cues);
        pairedCues.set(0,new CaptionCue(0,2400,"Pack 12 boxes,"));
        pairedCues.set(1,new CaptionCue(2400,5100,"then check 30 crates."));
        CaptionPatch coupled=CaptionPatch.create(pairedCues,paired,ZH,"Demo","Channel");
        CaptionPatch.Result both=coupled.validate(doc(coupled.version,
                "[0,\"alignment\",\"先装好12个盒子\"],[1,\"alignment\",\"再检查30个箱子\"]"));
        CaptionPatch.Screens pairDisplay=new CaptionPatch.Screens();
        CaptionWindow.Line left=new CaptionWindow.Line(0,0,pairedCues.get(0),paired[0],false,false,false,false);
        CaptionWindow.Line right=new CaptionWindow.Line(1,1,pairedCues.get(1),paired[1],false,false,false,false);
        check(pairDisplay.present(left,null,paired,false)==left,"first clause unexpectedly replaced");
        check(pairDisplay.present(left,both,paired,false)==left,"late review overwrote previous clause");
        check(pairDisplay.present(null,both,paired,false)==null,"stale cue during a short gap");
        check(pairDisplay.present(right,both,paired,false)==right,"partial application split a corrected pair");
        check(pairDisplay.present(left,both,paired,true).text.equals("先装好12个盒子"),"rewind missed corrected first half");
        check(pairDisplay.present(right,both,paired,true).text.equals("再检查30个箱子"),"rewind missed corrected second half");
        File dir=Files.createTempDirectory(new File(args[0]).toPath(),"patch").toFile();
        File decisions=File.createTempFile("decision-",".jsonl",new File(args[0]));
        CaptionAudit.Trace audit=new CaptionAudit.Trace(decisions);
        audit.decision(settings("a"),r,false,true,"");
        audit.decision(settings("a"),r,true,true,"");
        audit.decision(settings("a"),null,false,false,"stale");
        List<String> events=Files.readAllLines(decisions.toPath());
        check(events.size()==3&&!events.toString().contains("unit-secret"),"credential or missing decision");
        JSONObject applied=new JSONObject(events.get(0));
        check(applied.getBoolean("committed")&&applied.getJSONObject("delta").getJSONArray("edits").length()==2
                &&!applied.getBoolean("cacheHit")&&new JSONObject(events.get(1)).getBoolean("cacheHit"),"trace lost chosen IDs");
        JSONObject rejected=new JSONObject(events.get(2));
        check(!rejected.getBoolean("committed")&&!rejected.has("delta")&&"stale".equals(rejected.getString("error")),
                "a rejected proposal appeared as committed");
        CaptionPatchStore saved=new CaptionPatchStore(dir,"movie","asr",settings("a"),p);
        check(saved.load()==null,"unexpected hit");
        saved.save(r); check(saved.load().count==2,"cache reload");
        File[] files=dir.listFiles();
        check(files!=null&&files.length==1,"write not atomic");
        String body=new String(Files.readAllBytes(files[0].toPath()),StandardCharsets.UTF_8);
        check(!body.contains(BASE[3])&&!body.contains("unit-secret")&&!body.contains(TEXT[3]),"repeated source, credential or unchanged draft");
        check(new CaptionPatchStore(dir,"movie","manual",settings("a"),p).load()==null,"wrong track");
        check(new CaptionPatchStore(dir,"movie","asr",settings("b"),p).load()==null,"wrong model");
        check(new CaptionPatchStore(dir,"other","asr",settings("a"),p).load()==null,"wrong video");
        Files.write(files[0].toPath(),body.substring(0,body.length()/2).getBytes(StandardCharsets.UTF_8));
        check(saved.load()==null,"accepted torn patch");
        saved.save(empty); check(saved.load()!=null&&saved.load().count==0,"no-op must be cacheable");
        System.out.println("Versioned sparse patch, no-op, invalid batch rollback, stable screens and cache isolation passed.");
    }
}
