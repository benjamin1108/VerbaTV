package dev.luma.youtubetv;

import java.io.File;
import java.net.URL;
import java.net.URLConnection;
import java.net.URLStreamHandler;
import java.nio.file.Files;
import java.util.*;
import java.util.concurrent.TimeUnit;
import org.json.*;
import static dev.luma.youtubetv.CaptionPatchChecks.check;
import static dev.luma.youtubetv.CaptionPatchFlowChecks.*;

/** Exercise the real stream reader and player against deterministic failed draft envelopes. */
public final class DraftSequenceChecks {
    private static final int N=21;
    private static List<CaptionCue> cues;
    private static TranslationSettings settings;
    private static String response, recovery;
    private static boolean injectConflict;
    private static final List<Integer> singles=new ArrayList<>();
    private static final List<BitSet> repairs=new ArrayList<>();

    static String reply(String user)throws Exception {
        if(recovery!=null)return recovery;
        if(injectConflict && user.startsWith("Excerpt.") && !user.contains("Checklist [ID,end words]")) {
            int i=Integer.parseInt(user.substring(user.lastIndexOf(' ')+1));
            check((i==4||i==5)&&user.split("\n").length==3,"one disputed slot only");
            check(user.contains(new JSONArray().put(i).put(cues.get(i).text).toString()),"isolated wrong source");
            check(!singles.contains(i),"duplicate single");
            singles.add(i);
            return new JSONObject().put("cues",new JSONArray().put(
                    new JSONArray().put(i).put("分开"+i))).toString();
        }
        if(!user.contains("Checklist [ID,end words]")) {
            check(calls.size()==1,"Unbound retry after a discontinuity");
            return response;
        }
        int p=user.indexOf("Checklist [ID,end words]: ")+"Checklist [ID,end words]: ".length();
        JSONArray checklist=new JSONArray(user.substring(p,user.indexOf('\n',p)));
        check(checklist.length()<=12,"unbounded repair");
        BitSet ids=new BitSet();
        JSONArray result=new JSONArray();
        for(int n=0;n<checklist.length();n++) {
            JSONArray pair=checklist.getJSONArray(n);int i=pair.getInt(0);
            check(!ids.get(i),"duplicate target");ids.set(i);
            String text=injectConflict && (i==4||i==5)?"不同的场景":"核对"+i;
            result.put(new JSONArray().put(i).put(pair.getString(1)).put(text));
        }
        check(user.contains("Excerpt.") && !user.contains("a familiar phrase 0\""),
                "retry can still translate a neighboring cue's meaning");
        for(int i=0;i<N;i++)check(ids.get(i)==user.contains(new JSONArray().put(i).put(cues.get(i).text).toString()),
                "recovery must include exactly its source slots: "+i);
        repairs.add(ids);
        return new JSONObject().put("cues",result).toString();
    }

    static String wire(BitSet requested,int first,int blank,int begin,int until,int echo,boolean duplicate)throws Exception{
        JSONArray all=new JSONArray();
        for(int offset=0;offset<N;offset++) {
            int i=(first+offset)%N;
            if(!requested.get(i)||i>=begin&&i<until)continue;
            JSONArray row=new JSONArray().put(i);
            if(i==echo)row.put(cues.get(i).text);
            all.put(row.put(i==blank?"":i==until&&begin>=0?"错位":i==4&&blank==5?"提前说了下一句":"译文"+i));
            if(duplicate&&i==3)all.put(new JSONArray().put(3).put("不可重写"));
        }
        return new JSONObject().put("cues",all).toString();
    }
    static BitSet range(int start,int end){BitSet r=new BitSet();r.set(start,end);return r;}
    static void read(int first,BitSet targets,BitSet retry)throws Exception{
        calls.clear();
        BitSet expected=(BitSet)targets.clone();
        BitSet delivered=new BitSet();
        try {
            new TranslationService(cues).stream(settings,TranslationService.transcript(cues,0,N),targets,first,(i,s)->{
                check(!delivered.get(i)&&s.equals("译文"+i),"unbound or repeated delivery at "+i);
                delivered.set(i);
            });
            check(retry.isEmpty(),"must report incomplete draft");
        } catch(TranslationService.IncompleteReply partial){check(!retry.isEmpty(),"unexpected incomplete");}
        check(targets.equals(expected),"mutated requested IDs");
        expected.andNot(retry);
        check(delivered.equals(expected),"accepted "+delivered+" instead of "+expected);
    }
    static void player(File dir)throws Exception {
        response=wire(range(0,N),0,5,10,12,-1,true);
        calls.clear();repairs.clear();
        BitSet affected=range(3,6);affected.or(range(8,N));
        for(int open=0;open<2;open++){
            CaptionTranslator t=new CaptionTranslator(dir);
            try(t) {
                t.setTrack("talk","manual",cues,settings,60000);
                for(int i=0;i<450&&t.debugInfo().translated!=N;i++){t.displayAt(20);Thread.sleep(10);}
                check(t.debugInfo().translated==N,"not all rows recovered");
                check(t.displayAt(50).translation.equals("译文0"),"lost first draft");
                check(t.displayAt(50).translation.equals("译文0"),"rewrote paused cue");
            }
            check(t.awaitStopped(2,TimeUnit.SECONDS),"worker leak");
            String[] saved=CaptionCache.open(dir,"talk","manual",settings,cues).read(N);
            for(int i=0;i<N;i++)check(((affected.get(i)?"核对":"译文")+i).equals(saved[i]),"cache mismatch at "+i);
            BitSet all=new BitSet();
            for(BitSet ids:repairs){check(!all.intersects(ids),"unnecessary retranslation");all.or(ids);}
            check(affected.equals(all)&&calls.size()==1+repairs.size(),"wrong repair scope or paid on reopen");
        }
    }

    private static void confirmedSeparately(File dir)throws Exception {
        response=wire(range(0,N),0,5,-1,-1,-1,true);
        List<CaptionCue> original=new ArrayList<>(cues);
        cues.set(4,new CaptionCue(8800,11000,"particularly when filming"));
        cues.set(5,new CaptionCue(11000,13200,"in different locations."));
        calls.clear();repairs.clear();singles.clear();injectConflict=true;
        try{
            for(int open=0;open<2;open++){
                CaptionTranslator t=new CaptionTranslator(dir);
                try(t){
                    t.setTrack("isolated","manual",cues,settings,60000);
                    for(int i=0;i<720&&t.debugInfo().translated<N;i++){
                        check(!t.displayAt(0).translation.contains("不同的场景"),"unconfirmed screen");
                        Thread.sleep(10);
                    }
                    check(t.debugInfo().translated==N,"unresolved disputed cue");
                }
                check(t.awaitStopped(2,TimeUnit.SECONDS),"still running");
                String[] saved=CaptionCache.open(dir,"isolated","manual",settings,cues).read(N);
                check(singles.equals(Arrays.asList(4,5)) && calls.size()==4 && repairs.size()==1,
                        "billed again or rechecked an unrelated slot");
                for(int i=0;i<N;i++) {
                    String input=i==3?"核对":i==4||i==5?"分开":"译文";
                    check(saved[i].equals(input+i),"disputed translation written before confirmation "+i);
                }
            }
        } finally {cues=original;injectConflict=false;}
    }

    private static void repair(String a, String b, int[] expected) throws Exception {
        BitSet received=new BitSet();
        JSONArray out=new JSONArray();
        for(int i=3;i<7;i++) {
            String en=cues.get(i).text;
            String tail=en.substring(en.lastIndexOf(' ',en.lastIndexOf(' ')-1)+1);
            out.put(new JSONArray().put(i).put(tail).put(i==4?a:i==5?b:"合格"+i));
        }
        recovery=new JSONObject().put("cues",out).toString();
        try {
            new TranslationService(cues,true).stream(settings,"",range(3,7),3,(id,t)->received.set(id));
            check(expected.length==4,"a repeated response escaped a repair");
        }catch(TranslationService.IncompleteReply e){check(expected.length<4,"lost real repetition");}
        finally{ recovery=null; }
        BitSet wanted=new BitSet();for(int i:expected)wanted.set(i);
        check(received.equals(wanted),"published disputed slots "+received+" vs "+wanted);
    }

    public static void main(String[] args)throws Exception {
        URL.setURLStreamHandlerFactory(s->!"https".equals(s)?null:new URLStreamHandler(){
            protected URLConnection openConnection(URL url){return new Request(url);}
        });
        TranslationAccount.selected=TranslationSettings.Identity.signed("Test","draft@example.invalid",null,null);
        settings=profile(TranslationSettings.Provider.DASHSCOPE_CN,false);kind="sequence";
        cues=new ArrayList<>();
        for(int i=0;i<N;i++)cues.add(new CaptionCue(i*2200,(i+1)*2200,"a familiar phrase "+i,i,i,false,i==7,null,null));
        BitSet all=range(0,N);
        response=wire(all,0,-1,-1,-1,-1,true);read(0,all,new BitSet());
        BitSet sparse=(BitSet)all.clone();sparse.clear(2,5);sparse.clear(8,10);
        response=wire(sparse,10,-1,-1,-1,-1,true);read(10,sparse,new BitSet());
        response=wire(all,0,5,-1,-1,-1,true);read(0,all,range(3,6));
        response=wire(all,0,7,-1,-1,-1,false);read(0,all,range(7,8));
        response=wire(all,0,-1,10,12,15,false);BitSet withheld=range(8,N);withheld.clear(15);
        read(0,all,withheld);
        response=wire(all,0,-1,19,N,-1,false);read(0,all,range(17,N));
        response=wire(all,0,-1,0,8,-1,false).replace("错位","译文8");
        read(0,all,range(0,8));
        // The row delimiter or quotes can be damaged even though the slot
        // itself is unambiguous. Do not spread this failure to the suffix.
        for(String damaged:new String[]{"[10,\"unescaped \"word\".\"]","[10]","[10,\"left\"",
                "[10,\"first\"，\"second\"]"}) {
            response=wire(all,0,-1,-1,-1,-1,false).replace("[10,\"译文10\"]",damaged);
            read(0,all,range(8,11));
        }
        List<CaptionCue> speech=new ArrayList<>(cues);
        cues.set(4,new CaptionCue(8800,11000,"the collection was on display"));
        cues.set(5,new CaptionCue(11000,13200,"in every country."));
        repair("这批藏品在世界各地展出","世界各地",new int[]{3,6});
        repair("这批藏品在全球展示","",new int[]{6});
        repair("这批藏品在全球展出","在全球",new int[]{3,6});
        cues.set(4,new CaptionCue(8800,11000,"It opened in every country."));
        repair("它在世界各地开幕","世界各地",new int[]{3,4,5,6});
        cues=speech;
        player(Files.createTempDirectory(new File(args[0]).toPath(),"gap").toFile());
        confirmedSeparately(Files.createTempDirectory(new File(args[0]).toPath(),"retry").toFile());
        System.out.println("Ordered, wrapped and sparse drafts, empty slots, skipped IDs, explicit anchors and warm playback passed.");
    }
}
