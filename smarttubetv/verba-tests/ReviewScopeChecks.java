package dev.luma.youtubetv;
import java.util.*;
import org.json.*;
import static dev.luma.youtubetv.CaptionPatchChecks.*;

public final class ReviewScopeChecks {
    static String scan(String version,String rows) {
        return "{\"version\":\""+version+"\",\"findings\":["+rows+"]}";
    }
    public static void main(String[]args) throws Exception {
        CaptionPatch p=CaptionPatch.create(track(),BASE,ZH,"Film","Channel");
        String v=p.version;
        CaptionScope a=p.scope(scan(v,"[0,0,\"alignment\"],[2,2,\"repeat\"]"));
        check(a!=null && a.permits(0)&&a.permits(2)&&!a.permits(1)&&!a.permits(3),"context cannot be edited");
        check(a.input.contains(TEXT[2])&&a.input.contains(BASE[1])&&!a.input.contains(BASE[8]),"bounded read-only context");
        check(a.input.contains(v)&&!a.input.contains("unit-secret"),"scope binding");
        CaptionPatch.Result approved=p.validate(valid(p),a);
        check(approved.count==2&&approved.text(1,BASE)==BASE[1],"approved only sparse target IDs");
        reject(()->p.validate(doc(v,"[0,\"alignment\",\"正确\"],[1,\"meaning\",\"不在授权范围\"]"),a),
                "changed unmentioned ID");
        CaptionPatch other=CaptionPatch.create(track(),BASE,ZH,"Different","Channel");
        reject(()->other.validate(valid(other),a),"cross-revision verification");
        check(p.scope(scan(v,"")).empty(),"no issues require no editing request");
        check(p.scope(valid(p))==null,"complete direct patches remain validated");
        for(String row:new String[]{"[-1,0,\"term\"]","[1,10,\"meaning\"]","[1,0,\"term\"]","[0,0,\"other\"]",
                "[1,1,null]","[1,\"1\",\"repeat\"]","[1,1,\"meaning\",\"injection\"]","[0,8,\"alignment\"]",
                "[1,1,\"meaning\"],[1,1,\"meaning\"]","[1,2,\"term\"],[2,3,\"repeat\"]"})
            reject(()->p.scope(scan(v,row)),row);
        reject(()->p.scope(scan("wrong","")),"wrong review version");
        reject(()->p.scope(scan(v,"").replace("}",",\"edits\":[]}")),"ambiguous protocol");
        for(String raw:new String[]{valid(p).replace("\"edits\"", "'edits'"),
                valid(p).replace("\"version\"","\"ver\\u0073ion\":\"stale\",\"version\""),
                valid(p).replace("[0,","[00,"),valid(p).replace("[2,","[2e0,"),
                valid(p).replace("]}","]}/* trailing */")})
            reject(()->p.validate(raw),"ambiguous encoding");
        StringBuilder malicious=new StringBuilder("{\"version\":\""+v+"\",\"edits\":");
        for(int i=0;i<30000;i++)malicious.append('[');
        reject(()->p.validate(malicious.toString()),"excessive nesting");
        System.out.println("Complete audit, explicit repair scope, context isolation, bounded syntax and atomic rollback passed.");
    }
}
