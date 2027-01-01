package dev.luma.youtubetv;

import java.util.*;
import static dev.luma.youtubetv.CaptionPatchChecks.*;
import static dev.luma.youtubetv.ScopedTransactionChecks.*;

public final class CaptionLinkChecks {
    private static CaptionPatch pair(String en1,String en2,String zh1,String zh2) throws Exception {
        List<CaptionCue> c=track();
        c.set(0,new CaptionCue(0,1500,en1));c.set(1,new CaptionCue(1500,2700,en2));
        String[] base=BASE.clone();base[0]=zh1;base[1]=zh2;
        return CaptionPatch.create(c,base,ZH,"Source","Lab");
    }
    public static void main(String[] args)throws Exception {
        CaptionPatch p=pair("The first box has 15 cards,","the second has 42.","第一个盒子有42张","第二个有15张");
        String partial=issues(p.version,"[1,\"alignment\"]");
        CaptionLinks l=p.links(partial);
        check(l.needed() && l.input.contains("15 cards")&&l.input.contains("第二个有15张")&&!l.input.contains(TEXT[6]),
                "look at both sides of the incomplete fact pair");
        check(l.version.length()==12&&!l.version.equals(p.version),"independent authorization");
        reject(()->l.resolve(issues(p.version,"[0,\"alignment\"],[1,\"alignment\"]")),"earlier version");
        reject(()->l.resolve(issues(l.version,"[0,\"alignment\"]")),"partial permission");
        reject(()->l.resolve(issues(l.version,"[1,\"alignment\"],[0,\"alignment\"]")),"unordered");
        reject(()->l.resolve(issues(l.version,"[0,\"alignment\"],[1,\"alignment\"],[2,\"alignment\"]")),"extra ID");
        check(l.resolve(issues(l.version,"")).finish().count==0,"declined link authorizes no changes");
        CaptionRepairs full=l.resolve(issues(l.version,"[0,\"alignment\"],[1,\"alignment\"]"));
        check(full.size()==1&&full.input().contains("可改编号 [0,1]"),"only explicitly confirmed pair");
        full.take(changes(full.version(),"[0,\"第一个盒子有15张\"],[1,\"第二个有42张\"]"));
        check(full.finish().count==2,"confirmed corrections");
        CaptionRepairs unsafe=l.resolve(issues(l.version,"[0,\"alignment\"],[1,\"alignment\"]"));
        reject(()->unsafe.take(changes(unsafe.version(),"[0,\"第一个盒子有14张\"]")),"wrong amount");
        CaptionRepairs one=l.resolve(issues(l.version,"[0,\"alignment\"],[1,\"alignment\"]"));
        reject(()->{one.take(changes(one.version(),"[0,\"第一个盒子有15张\"]"));one.finish();},"half of swapped facts");
        check(!p.links(issues(p.version,"")).needed(),"never manufacture a problem from digits alone");
        check(!p.links(issues(p.version,"[0,\"repeat\"],[1,\"alignment\"]")).needed(),"already covered");
        for(CaptionPatch q:Arrays.asList(pair("Say 15 again.","Say 15 again.","再说15","再说15"),
                pair("I waited for 7","days.","我等了","7天"),
                pair("There were 13.","Then there were 15.","有14个","有13个"))) {
            check(!q.links(issues(q.version,"[0,\"alignment\"]")).needed(),"ambiguous match must not expand");
        }
        System.out.println("Paired numeric transfer, explicit second nomination, no silent expansion and complete repairs passed.");
    }
}
