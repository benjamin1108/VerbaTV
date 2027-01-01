package dev.luma.youtubetv;

import java.util.*;
import static dev.luma.youtubetv.CaptionPatchChecks.*;

/** Final comparison can only select between complete, already validated options. */
public final class CaptionChoiceChecks {
    static String pick(String version,String rows) {
        return "{\"version\":\""+version+"\",\"choices\":["+rows+"]}";
    }
    public static void main(String[]args)throws Exception{
        List<CaptionCue> cues=new ArrayList<>(track());
        String[] draft=Arrays.copyOf(BASE,18);
        for(int i=9;i<18;i++) {
            cues.add(new CaptionCue(i*2200,i*2200+2000,"Another thought."));
            draft[i]="另一个想法";
        }
        CaptionPatch p=CaptionPatch.create(cues,draft,ZH,"Video","Channel");
        String edits="[0,\"alignment\",\"为确保万无一失，\"],[2,\"repeat\",\"来核实结果\"],[14,\"meaning\",\"还有个想法\"]";
        CaptionPatch.Result proposal=p.validate(doc(p.version,edits));
        CaptionChoices gate=p.choices(proposal);
        check(gate.count()==2&&gate.input.contains(draft[0])&&gate.input.contains(draft[1])&&gate.input.contains(TEXT[3])
                &&gate.input.contains("来核实结果")&&gate.input.contains("还有个想法")&&!gate.input.contains(TEXT[8]),
                "overlapping neighborhoods must be one option, not a mixture");
        check(gate.input.contains("相邻字幕")&&gate.input.contains("[1,\"we brought")
                &&gate.input.contains("[2,\"to validate"),"show concrete old and new rows for a removed overlap");
        List<CaptionCue> repeated=new ArrayList<>(cues);
        repeated.set(2,new CaptionCue(6000,8600,TEXT[1]));
        CaptionPatch retold=CaptionPatch.create(repeated,draft,ZH,"Video","Channel");
        CaptionChoices genuine=retold.choices(retold.validate(doc(retold.version,edits)));
        check(!genuine.input.contains("相邻字幕"),"a real source repeat was presented as evidence for deletion");
        check(!gate.version.equals(p.version),"unbound votes");
        String use="[0,\"use\"],[1,\"keep\"]",keep="[0,\"keep\"],[1,\"keep\"]";
        CaptionPatch.Result result=gate.select(pick(gate.version,use));
        check(result.count==2&&result.text(14,draft)==draft[14]&&result.text(2,draft).equals("来核实结果"),
                "selection rewrote unapproved or unchanged row");
        check(gate.select(pick(gate.version,keep)).count==0,"must be safe to prefer the original");
        check(gate.select(pick(gate.version,use)).document.equals(result.document),"no-op replay");
        for(String bad:new String[]{"","[0,\"use\"]","[0,\"use\"],[0,\"keep\"]","[0,\"use\"],[2,\"keep\"]",
                "[1,\"use\"],[0,\"keep\"]","[0,1],[1,0]","[0,\"use\"],[1,\"write\"]",
                "[0,\"use\"],[1,\"keep\",\"rewrite\"]","[0,\"use\"],[1,\"keep\"],[2,\"use\"]"})
            reject(()->gate.select(pick(gate.version,bad)),"missing or conflicting choices "+bad);
        reject(()->gate.select(pick(p.version,use)),"earlier version used to select");
        reject(()->p.validate(pick(p.version,keep)),"votes are not changes");
        CaptionChoices second=p.choices(p.validate(doc(p.version,edits.replace("还有个想法","有另外的想法"))));
        reject(()->second.select(pick(gate.version,use)),"vote for different content");
        check(p.choices(p.validate(doc(p.version,""))).count()==0,"no-op goes directly to cache");
        System.out.println("Atomic semantic choice, neighboring context, unchanged IDs, stale decisions and replay passed.");
    }
}
