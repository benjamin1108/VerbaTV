package dev.luma.youtubetv;

import org.json.*;
import static dev.luma.youtubetv.CaptionPatchChecks.*;

/** The model locates problems before local rewrites. No intermediate result can be displayed. */
public final class ScopedTransactionChecks {
    static String issues(String v,String ids){return "{\"version\":\""+v+"\",\"issues\":["+ids+"]}";}
    static String changes(String v,String rows){return "{\"version\":\""+v+"\",\"replacements\":["+rows+"]}";}
    static final String NAMES="[0,\"alignment\"],[2,\"repeat\"]";
    static CaptionRepairs transaction(CaptionPatch plan)throws Exception{
        return plan.repairs(issues(plan.version,NAMES));
    }
    public static void main(String[]args)throws Exception {
        CaptionPatch plan=CaptionPatch.create(track(),BASE,ZH,"Title","Channel");
        String v=plan.version;
        CaptionRepairs t=transaction(plan);
        check(t.size()==2 && t.ready()==0,"two independent edits must not authorize the row between them");
        check(t.input().contains(BASE[0])&&t.input().contains(TEXT[2])&&!t.input().contains(TEXT[7]),"nearby context only");
        String first=t.version();
        check(t.input().contains("\"version\":\""+first+"\"")&&!CaptionRepairs.CORRECT.contains("原样抄写\""),
                "template must carry the bound version and not a placeholder");
        check(plan.input.contains("\"version\":\""+v+"\""),"diagnosis needs actual version");
        check(t.input().contains(first)&&!first.equals(v),"subtask revision");
        reject(t::finish,"commit before all responses");
        t.take(changes(first,"[0,\"为确保万无一失，\"]"));
        check(t.ready()==1&&!first.equals(t.version()),"scope revision did not change");
        reject(t::finish,"commit after only one complete response");
        t.take(changes(t.version(),"[2,\"来核实结果\"]"));
        CaptionPatch.Result ok=t.finish();
        check(ok.count==2&&ok.text(1,BASE)==BASE[1]&&ok.document.equals(plan.validate(valid(plan)).document),
                "commit must equal a validated direct diff with original reasons");
        check(plan.validate(ok.document).document.equals(ok.document),"idempotence");
        CaptionRepairs no=plan.repairs(issues(v,""));
        check(no.size()==0&&no.finish().count==0,"no-op must need no local call");
        // Unordered diagnoses, duplicate overlaps, and bounded [start,end,reason] ranges
        // canonicalize deterministically to sorted unique IDs without authorizing neighbors.
        CaptionRepairs unordered=plan.repairs(issues(v,"[2,\"repeat\"],[0,\"alignment\"]"));
        check(unordered.size()==2&&unordered.input().contains("可改编号 [0]"),"unordered diagnosis canonicalized");
        CaptionRepairs deduped=plan.repairs(issues(v,"[0,\"term\"],[0,\"repeat\"]"));
        check(deduped.size()==1,"duplicate IDs coalesced");
        CaptionRepairs ranged=plan.repairs(issues(v,"[0,1,\"alignment\"]"));
        check(ranged.size()==1&&ranged.input().contains("可改编号 [0,1]")&&!ranged.input().contains("待校 [2,"),
                "range triple expanded strictly within bounds");
        for(String invalid:new String[]{"[-1,\"meaning\"]","[9,\"meaning\"]","[1,\"typo\"]",
                "[2,0,\"repeat\"]","[0,40,\"repeat\"]","[0,1,2,\"repeat\"]",
                "[0.0,\"term\"]","[\"1\",\"alignment\"]",
                "[0,\"term\"],[1,\"term\"],[2,\"term\"],[3,\"term\"]"})
            reject(()->plan.repairs(issues(v,invalid)),"issue shape or budget: "+invalid);
        reject(()->plan.repairs(issues("000000000000",NAMES)),"stale review");
        reject(()->plan.validate(issues(v,"")),"diagnosis treated as edits");
        reject(()->plan.validate(changes(v,"")),"unbound replacement treated as edits");
        for(String bad:new String[]{"[1,\"只读行\"]","[0,\"不可跨组\"]","[2,\"重复\"],[2,\"冲突\"]","[2,\"\"]",
                "[2,\"数值28\"]","[2,\"---\"]","[2,\"我们请来了工程师安\"]","[2,\"语义\",\"额外字段\"]"}){
            CaptionRepairs r=transaction(plan);
            r.take(changes(r.version(),"[0,\"为确保万无一失，\"]"));
            reject(()->{r.take(changes(r.version(),bad));r.finish();},"unsafe second reply "+bad);
            reject(r::finish,"an invalid subtask left a committable prefix");
        }
        CaptionRepairs early=transaction(plan);
        reject(()->early.take(changes(early.version(),"[0,\"\"]")),"wasted a second request after malformed text");
        reject(early::input,"a failed chapter was allowed to continue");
        String[] shifted=BASE.clone();
        shifted[3]="只有几帧";shifted[4]="这24帧没有出售";
        CaptionPatch transfer=CaptionPatch.create(track(),shifted,ZH,"Title","Channel");
        check(transfer.input.contains("adjacent_number_transfer IDs 3,4"),"numeric migration lost its second endpoint");
        check(!plan.input.contains("adjacent_number_transfer"),"annotated unchanged numbers");
        CaptionRepairs r=transaction(plan);
        r.take(changes(r.version(),""));
        reject(()->r.take(changes(first,"")),"stale no-op from a sibling");
        reject(r::finish,"missing final response");
        System.out.println("Strict per-ID diagnoses, bounded independent corrections, complete atomic commit or rollback passed.");
    }
}
