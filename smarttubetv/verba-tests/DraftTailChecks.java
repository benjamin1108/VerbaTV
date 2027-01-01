package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.util.ArrayList;
import java.util.concurrent.CountDownLatch;
import java.util.concurrent.TimeUnit;
import static dev.luma.youtubetv.CaptionPatchFlowChecks.*;
import java.util.BitSet;
import java.util.List;
import static dev.luma.youtubetv.CaptionPatchChecks.check;

/** A clean but incomplete answer can renumber the remaining translations without leaving an ID gap. */
public final class DraftTailChecks {
    private static final int TOTAL=32;
    private static BitSet span(int a,int b) {
        BitSet ids=new BitSet();
        ids.set(a,b);
        return ids;
    }

    private static void run(int until, boolean clean, boolean echoed, boolean independent) throws Exception {
        List<CaptionCue> cues=new ArrayList<>();
        for(int i=0;i<TOTAL;i++)cues.add(new CaptionCue(2000*i,2000*i+1900,
                i==11?"We shipped 793 units.":i==22?"Waiting for 185 crates.":"Continue the report."));
        BitSet missing=span(0,TOTAL),accepted=new BitSet();
        DraftSequence batch=new DraftSequence(cues,missing,0,(i,s)->{
            check(!accepted.get(i)&&!s.isEmpty(),"one publication per ID");
            accepted.set(i);
        },null);
        for(int i=0;i<until;i++){
            String text=i==11?"售出了793件":i==21?"等待185箱":i>=27?"最后一项":"接着说";
            batch.accept(i,text,echoed&&i==24);
            if(i==0)check(accepted.get(0),"lost the immediate preview");
        }
        batch.finish(clean);
        BitSet expected=span(0,until);
        if(!independent&&clean&&until<TOTAL)expected.clear(echoed?25:12,TOTAL);
        check(expected.equals(accepted),"unbound tail published after a clean early finish: "+accepted);
        BitSet wanted=span(0,TOTAL);wanted.andNot(expected);
        check(wanted.equals(missing),"repair scope differs");
        if(!wanted.isEmpty()&&clean)check(batch.needsChecklist,"unbound retry");
    }

    private static final BitSet repaired=new BitSet();

    private static byte[] packet(boolean gemini, String text) throws Exception {
        JSONObject e=gemini ? new JSONObject().put("candidates",new JSONArray().put(new JSONObject()
                .put("content",new JSONObject().put("parts",new JSONArray().put(new JSONObject().put("text",text))))))
            : new JSONObject().put("choices",new JSONArray().put(new JSONObject()
                .put("delta",new JSONObject().put("content",text))));
        return ("data: "+e+"\n\n").getBytes(StandardCharsets.UTF_8);
    }

    static InputStream reply(String user,boolean gemini)throws Exception {
        JSONArray rows=new JSONArray();
        String key="Checklist [ID,end words]: ";
        boolean first=!user.contains(key);
        if(first){
            check(calls.size()==1,"unexpected full retranslation");
            for(int i=0;i<TOTAL-3;i++)rows.put(new JSONArray().put(i).put(i==11?"预算是793美元":"先前版本"+i));
        }else{
            int start=user.indexOf(key)+key.length();
            JSONArray checklist=new JSONArray(user.substring(start,user.indexOf('\n',start)));
            check(checklist.length()<=12,"repair batch too long");
            for(int j=0;j<checklist.length();j++){
                JSONArray item=checklist.getJSONArray(j);
                int i=item.getInt(0);
                check(!repaired.get(i),"repeated paid request");
                repaired.set(i);
                rows.put(new JSONArray().put(i).put(item.getString(1)).put("重新核实"+i));
            }
        }
        byte[] content=packet(gemini,new JSONObject().put("cues",rows).toString());
        String end=gemini ? "data: {\"candidates\":[{\"finishReason\":\"STOP\"}]}\n\n"
                          : "data: [DONE]\n\n";
        return new SequenceInputStream(new ByteArrayInputStream(content),
                new ByteArrayInputStream(end.getBytes(StandardCharsets.UTF_8)){
            @Override public synchronized int read(byte[] b,int off,int len) {
                if(first) {
                    arrived.countDown();
                    try { if(!release.await(5,TimeUnit.SECONDS))throw new AssertionError("blocked read"); }
                    catch(InterruptedException e){Thread.currentThread().interrupt();return -1;}
                }
                return super.read(b,off,len);
            }
        });
    }

    private static void player(File dir,TranslationSettings.Provider provider,boolean cancel)throws Exception{
        TranslationSettings s=profile(provider,false);
        List<CaptionCue> cues=new ArrayList<>();
        for(int i=0;i<TOTAL;i++)cues.add(new CaptionCue(i*2000,i*2000+1850,
                i==11?"The budget is 793 dollars.":"Let us proceed."));
        kind="dense-"+provider+"-"+cancel;
        calls.clear();repaired.clear();arrived=new CountDownLatch(1);release=new CountDownLatch(1);
        try(CaptionTranslator t=new CaptionTranslator(dir)){
            t.setTrack(kind,"manual",cues,s,65000);
            for(int i=0;i<200&&arrived.getCount()>0;i++){t.displayAt(0);Thread.sleep(5);}
            check(arrived.getCount()==0,"no streaming preview");
            String[] disk=CaptionCache.open(dir,kind,"manual",s,cues).read(TOTAL);
            check(disk[11]!=null&&disk[16]==null,"tentative text persisted");
            check(t.displayAt(32100).translation.equals("先前版本16"),"first pass not viewable");
            if(cancel) {
                t.pause();
                release.countDown();
                check(t.displayAt(36100).translation.isEmpty(),"cancelled preview became visible");
                return;
            }
            release.countDown();
            for(int i=0;i<1000&&t.debugInfo().translated!=TOTAL;i++){
                check(t.displayAt(32100).translation.equals("先前版本16"),"rewrote a visible preview");
                Thread.sleep(8);
            }
            check(t.debugInfo().translated==TOTAL,"repair not completed");
            check(repaired.equals(span(12,TOTAL)),"rechecked outside uncertain suffix "+repaired);
            check(t.displayAt(32100).translation.equals("先前版本16"),"changed paused screen");
            check(t.displayAt(34150).translation.equals("重新核实17"),"new segment did not advance");
            check(t.displayAt(32100).translation.equals("重新核实16"),"seek failed to use correction");
        }finally{release.countDown();}
        String[] saved=CaptionCache.open(dir,kind,"manual",s,cues).read(TOTAL);
        for(int i=12;i<TOTAL;i++)check(("重新核实"+i).equals(saved[i]),"cache mismatch "+i);
        int paid=calls.size();
        try(CaptionTranslator next=new CaptionTranslator(dir)){
            next.setTrack(kind,"manual",cues,s,65000);
            for(int i=0;i<200&&next.debugInfo().translated<TOTAL;i++){next.displayAt(32100);Thread.sleep(5);}
            check(next.displayAt(32100).translation.equals("重新核实16")&&calls.size()==paid,"paid on reopen");
        }
    }

    public static void main(String[] args)throws Exception {
        URL.setURLStreamHandlerFactory(protocol->!"https".equals(protocol)?null:new URLStreamHandler(){
            protected URLConnection openConnection(URL u){return new Request(u);}
        });
        TranslationAccount.selected=TranslationSettings.Identity.signed("Test","fixture@example.invalid",null,null);
        File dir=Files.createTempDirectory(new File(args[0]).toPath(),"tail").toFile();
        run(29,true,false,false);
        run(29,true,true,false);
        run(29,false,false,true);
        run(TOTAL,true,false,true);
        player(dir,TranslationSettings.Provider.DASHSCOPE_CN,false);
        player(dir,TranslationSettings.Provider.GEMINI,false);
        player(dir,TranslationSettings.Provider.DASHSCOPE_CN,true);
        System.out.println("Dense early completion, source anchors, transport cut and complete draft checks passed.");
    }
}
