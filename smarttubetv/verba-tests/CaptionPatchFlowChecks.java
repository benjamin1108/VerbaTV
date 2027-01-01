package dev.luma.youtubetv;

import org.json.JSONArray;
import org.json.JSONObject;
import javax.net.ssl.HttpsURLConnection;
import java.io.*;
import java.net.*;
import java.nio.charset.StandardCharsets;
import java.security.cert.Certificate;
import java.util.List;
import java.util.concurrent.*;
import java.util.regex.*;

import static dev.luma.youtubetv.CaptionPatchChecks.*;
import static dev.luma.youtubetv.TranslationSettings.Provider.*;

/** Both production provider schemas, synthetic identities and in-memory HTTPS. No credentials or external traffic. */
public final class CaptionPatchFlowChecks {
    static final List<CaptionCue> CUES=track();
    static final List<Request> calls=new CopyOnWriteArrayList<>();
    static volatile String kind;
    static volatile CountDownLatch arrived, release;
    static TranslationSettings profile(TranslationSettings.Provider provider,boolean on)throws Exception{
        TranslationSettings.Profile p=TranslationSettings.profile(null);
        p.put(provider,"fixture-not-a-key","translation-model");
        p.save(null,provider,ZH,TranslationSettings.BILINGUAL,on);
        return TranslationSettings.load(null);
    }
    static final class Request extends HttpsURLConnection {
        final ByteArrayOutputStream sent =new ByteArrayOutputStream();
        volatile boolean closed;
        Request(URL u){super(u);calls.add(this);}
        public void connect(){}
        public OutputStream getOutputStream(){return sent;}
        public void disconnect(){closed=true;}
        public boolean usingProxy(){return false;}
        public String getCipherSuite(){return "fixture";}
        public Certificate[] getLocalCertificates(){return null;}
        public Certificate[] getServerCertificates(){return null;}
        public int getResponseCode(){return kind.equals("context")?413:kind.equals("refused")?403:200;}
        private String delta(boolean gemini,String text) throws Exception {
            JSONObject msg=gemini?new JSONObject().put("candidates",new JSONArray().put(new JSONObject().put("content",
                    new JSONObject().put("parts",new JSONArray().put(new JSONObject().put("text",text)))))):
                    new JSONObject().put("choices",new JSONArray().put(new JSONObject().put("delta",new JSONObject().put("content",text))));
            return "data: "+msg+"\n\n";
        }
        public InputStream getInputStream() throws IOException {
            try{
                JSONObject body=new JSONObject(sent.toString("UTF-8"));
                boolean gemini=body.has("contents");
                String user=gemini?body.getJSONArray("contents").getJSONObject(0).getJSONArray("parts").getJSONObject(0).getString("text"):
                        body.getJSONArray("messages").getJSONObject(1).getString("content");
                if(user.contains("终审版本 ")) {
                    Matcher m=Pattern.compile("终审版本 ([a-f0-9]{12})").matcher(user);
                    check(m.find()&&user.contains(BASE[1])&&user.contains("来核实结果"),"missing original and option");
                    String choice=CaptionChoiceChecks.pick(m.group(1),"[0,\"use\"]");
                    String end=gemini?"data: {\"candidates\":[{\"finishReason\":\"STOP\"}]}\n\n":"data: [DONE]\n\n";
                    return bytes(delta(gemini,choice)+end);
                }
                if(kind.startsWith("staged")){
                    Matcher revision=Pattern.compile("version: ([a-f0-9]{12})").matcher(user);
                    check(revision.find(),"missing version");
                    String rev=revision.group(1),answer;
                    if(user.contains("可改编号 ")) {
                        check(!user.contains(BASE[8]) && user.contains(BASE[1]),"only nearby rows may be included");
                        if(user.contains("可改编号 [0]")) {
                            if(kind.startsWith("staged-token")) {
                                String limit="data: {\"choices\":[{\"finish_reason\":\"length\"}]}\n\n";
                                if(calls.size()==2){
                                    check(body.getBoolean("enable_thinking"),"test requires enabled deliberation");
                                    if(kind.equals("staged-token-partial"))return bytes(delta(false,"{\"version\":")+limit);
                                    return bytes(limit);
                                }
                                check(calls.size()==3&&!body.getBoolean("enable_thinking")
                                        &&body.getInt("max_tokens")<=4096,"unbounded retry");
                                if(kind.equals("staged-token-twice"))return bytes(limit);
                            }
                            answer=ScopedTransactionChecks.changes(rev,"[0,\"为确保万无一失，\"]");
                        } else {
                            check(user.contains("可改编号 [2]"),"unrequested scope");
                            arrived.countDown();
                            if(!release.await(5,TimeUnit.SECONDS))throw new IOException();
                            answer=ScopedTransactionChecks.changes(rev,kind.equals("staged-bad")?
                                    "[1,\"越界\"]":"[2,\"来核实结果\"]");
                        }
                    } else {
                        for(int i=0;i<BASE.length;i++)check(user.contains(BASE[i])&&user.contains(TEXT[i]),"missing pair");
                        answer=ScopedTransactionChecks.issues(rev,ScopedTransactionChecks.NAMES);
                    }
                    String end=gemini?"data: {\"candidates\":[{\"finishReason\":\"STOP\"}]}\n\n":"data: [DONE]\n\n";
                    return bytes(delta(gemini,answer)+end);
                }
                if(kind.equals("upgrade") && user.contains("Translate ONLY these IDs")) {
                    JSONArray reply=new JSONArray();
                    for (int i=0;i<16;i++) reply.put(new JSONArray().put(i).put("Line "+i).put("新译文"+i));
                    return bytes(delta(false,new JSONObject().put("cues",reply).toString())+"data: [DONE]\n\n");
                }
                if(kind.equals("upgrade")) {
                    check(user.contains("新译文0") && !user.contains("旧精校") && !user.contains("下一行抢译"),"stale input");
                    Matcher revision=Pattern.compile("version: ([a-f0-9]{12})").matcher(user);
                    check(revision.find(),"missing revision");
                    return bytes(delta(false,doc(revision.group(1),""))+"data: [DONE]\n\n");
                }
                if(kind.startsWith("dense-")) {
                    return DraftTailChecks.reply(user,gemini);
                }
                if(kind.equals("sequence")) {
                    String wire=DraftSequenceChecks.reply(user);
                    return bytes(delta(gemini,wire)+"data: [DONE]\n\n");
                }
                if(kind.equals("landing")) {
                    arrived.countDown();
                    if(!release.await(5,TimeUnit.SECONDS))throw new IOException("delayed fixture");
                    String filled=new JSONObject().put("cues",new JSONArray()
                            .put(new JSONArray().put(0).put("Start now.").put("出发吧。"))
                            .put(new JSONArray().put(1).put("Keep going.").put("接着向前走。"))).toString();
                    return bytes(delta(false,filled)+"data: [DONE]\n\n");
                }
                if(kind.equals("source-pair")) {
                    String prompt=gemini?body.getJSONObject("systemInstruction").getJSONArray("parts")
                            .getJSONObject(0).getString("text"):body.getJSONArray("messages").getJSONObject(0).getString("content");
                    check(prompt.equals(CaptionPrompts.instructions(ZH,false,false)),"must preserve ordinary draft prompt");
                    check(user.contains("Translate ONLY these IDs")&&user.contains("0-15"),"target set");
                    JSONArray lines=new JSONArray();
                    for(int i=0;i<16;i++) {
                        String en=i==2?"Line 3":i==4?"Line 40":"Line "+i;
                        lines.put(new JSONArray().put(i).put(en).put(i==6?"。":"译文"+i));
                    }
                    lines.put(new JSONArray().put(0).put("Line 0").put("重写"));
                    String raw=new JSONObject().put("cues",lines).toString();
                    return bytes(delta(gemini,raw.substring(0,13))+delta(gemini,raw.substring(13))+"data: [DONE]\n\n");
                }
                if(user.contains("Translate ONLY these IDs")){
                    check(user.contains("order (inclusive ranges): 8"),"must finish missing draft first");
                    return bytes(delta(gemini,"{\"cues\":[[8,\"这是最后一行\"]]}")+"data: [DONE]\n\n");
                }
                for(int i=0;i<BASE.length;i++) check(user.contains(BASE[i])&&user.contains(TEXT[i]),"not complete "+i);
                check(!user.contains("fixture-not-a-key") && !user.contains("Review ONLY these IDs"),"legacy prompt");
                Matcher v=Pattern.compile("version: ([a-f0-9]{12})").matcher(user);
                check(v.find(),"revision missing");
                String edits="[0,\"alignment\",\"为确保万无一失，\"],[2,\"repeat\",\"来核实结果\"]";
                if(kind.equals("bad"))edits+=",[3,\"term\",\"错误数值45\"]";
                if(kind.equals("none"))edits="";
                String answer=doc(v.group(1),edits);
                String end=gemini?"data: {\"candidates\":[{\"finishReason\":\"STOP\"}]}\n\n":"data: [DONE]\n\n";
                if(kind.equals("length"))end="data: {\"choices\":[{\"finish_reason\":\"length\"}]}\n\n";
                if(kind.equals("eof"))end="";
                if(kind.equals("truncated"))answer=answer.substring(0,answer.length()-1);
                if(kind.equals("blocked")){
                    arrived.countDown();
                    if(!release.await(5,TimeUnit.SECONDS))throw new IOException();
                }
                return bytes(delta(gemini,answer.substring(0,answer.length()/2))+delta(gemini,answer.substring(answer.length()/2))+end);
            }catch(Exception ex){throw new IOException(ex);}
        }
        private static InputStream bytes(String text){return new ByteArrayInputStream(text.getBytes(StandardCharsets.UTF_8));}
    }

    static void seed(File dir,String id,TranslationSettings s,boolean incomplete){
        CaptionCache cache=CaptionCache.open(dir,id,"asr",s,CUES);
        for(int n=0;n<BASE.length-(incomplete?1:0);n++)check(cache.append(n,BASE[n]),"seed");
        CaptionCache.open(dir,id,"asr",s,CUES,true).appendProof(new CaptionReview.Group(2,2,"旧版错误重复"),BASE);
    }

    static void spin(CaptionTranslator t,int state)throws Exception{
        for(int i=0;i<240;i++){
            t.displayAt(200);
            if((state==0&&arrived.getCount()==0)||(state==1&&t.debugInfo().processed==BASE.length)||
                    (state==2&&t.debugInfo().translated==BASE.length))return;
            Thread.sleep(10);
        }
        throw new AssertionError("timeout "+kind+" "+state+" "+t.debugInfo().detail+" "+calls.size());
    }
    static void run(File dir,TranslationSettings.Provider provider)throws Exception{
        String id=provider.name();
        TranslationSettings s=profile(provider,true);
        calls.clear();seed(dir,id,s,true);kind="blocked";
        arrived=new CountDownLatch(1);release=new CountDownLatch(1);
        try(CaptionTranslator t=new CaptionTranslator(dir)){
            t.setTrack(id,"asr",CUES,s,30000);
            spin(t,0);check(calls.size()==2,"one missing draft, one complete review");
            check(t.displayAt(300).translation.equals(BASE[0]),"show first draft immediately");
            release.countDown();spin(t,1);
            check(t.displayAt(500).translation.equals(BASE[0]),"background revision changed active screen");
            check(t.displayAt(6200).translation.equals("来核实结果"),"eligible future replacement");
            check(t.displayAt(200).translation.equals("为确保万无一失，"),"seek uses approved version");
            check(t.debugInfo().progress().contains("2 条"),"show actual changed count");
            check(calls.size()==3,"one first draft, one proposal and one comparison");
            t.setTrack(id,"asr",CUES,s,30000);spin(t,1);
            check(t.displayAt(200).translation.equals("为确保万无一失，"),"cached revision skipped first screen on re-entry");
            check(t.displayAt(6200).translation.equals("来核实结果")&&calls.size()==3,"read cached revision without re-billing");
            check(calls.get(0).closed&&calls.get(1).closed&&calls.get(2).closed,"leaked request");
        }
        calls.clear();s=profile(provider,false);
        try(CaptionTranslator t=new CaptionTranslator(dir)){
            t.setTrack(id,"asr",CUES,s,30000);spin(t,2);
            check(t.displayAt(6100).translation.equals(BASE[2])&&calls.isEmpty(),"disabled review must bypass all revisions");
        }
    }
    private static void upgradeThroughPlayer(File dir)throws Exception {
        calls.clear();kind="upgrade";
        TranslationSettings s=profile(DASHSCOPE_CN,true);
        List<CaptionCue> track=new java.util.ArrayList<>();
        String[] stale=new String[16];
        for(int i=0;i<16;i++) {
            track.add(new CaptionCue(i*2200,i*2200+2000,"Line "+i,i,i,false,true,null,null));
            stale[i]="下一行抢译"+(i+1);
        }
        PathGuard old=new PathGuard(DraftUpgradeChecks.oldJournal(dir,"upgrade","manual",s,track,stale,false));
        PathGuard proof=new PathGuard(DraftUpgradeChecks.oldJournal(dir,"upgrade","manual",s,track,stale,true));
        for(int launch=0;launch<2;launch++) {
            try(CaptionTranslator tr=new CaptionTranslator(dir)){
                tr.setTrack("upgrade","manual",track,s,36000);
                for(int i=0;i<350;i++){
                    CaptionTranslator.Frame frame=tr.displayAt(50);
                    check(frame.translation.isEmpty()||frame.translation.equals("新译文0"),"stale draft displayed");
                    if(tr.debugInfo().processed==16)break;
                    Thread.sleep(10);
                }
                check(tr.debugInfo().processed==16&&tr.displayAt(50).translation.equals("新译文0"),"incomplete upgrade");
                check(tr.displayAt(2350).translation.equals("新译文1") && calls.size()==2,"repeated model call on reopen");
                check(!s.superseded() && s.accountId.equals(TranslationSettings.load(null).accountId),"profile changed");
                old.verify();proof.verify();
            }
        }
        System.out.println("Two player sessions over populated manual v2 records: no stale frame, two calls then zero.");
    }
    static final class PathGuard {
        final java.nio.file.Path file;
        final byte[] before;
        PathGuard(java.nio.file.Path path)throws IOException{file=path;before=java.nio.file.Files.readAllBytes(path);}
        void verify()throws IOException{check(java.util.Arrays.equals(before,java.nio.file.Files.readAllBytes(file)),"cache wiped");}
    }
    private static void staged(File dir,TranslationSettings.Provider provider,boolean valid)throws Exception{
        TranslationSettings s=profile(provider,true);
        String id=provider.name()+"-scope-"+valid;
        calls.clear();kind=valid?"staged":"staged-bad";seed(dir,id,s,false);
        arrived=new CountDownLatch(1);release=new CountDownLatch(1);
        try(CaptionTranslator t=new CaptionTranslator(dir)){
            t.setTrack(id,"asr",CUES,s,30000);
            spin(t,0);
            check(calls.size()==3&&t.displayAt(200).translation.equals(BASE[0]),"first scope leaked");
            release.countDown();spin(t,1);
            check(t.displayAt(200).translation.equals(BASE[0]),"changed screen during pause");
            check(t.displayAt(6100).translation.equals(valid?"来核实结果":BASE[2]),"wrong future handoff");
            check(t.displayAt(200).translation.equals(valid?"为确保万无一失，":BASE[0]),"partial or stale patch");
            check(calls.size()==(valid?4:3),"exactly one final comparison, never compare an invalid batch");
            if(valid) {
                t.setTrack(id,"asr",CUES,s,30000);spin(t,1);
                check(calls.size()==4&&t.displayAt(200).translation.equals("为确保万无一失，"),"re-billed review");
            }
        }
    }

    private static void thinkingBudget(File dir)throws Exception{
        TranslationSettings.Profile p=TranslationSettings.profile(null);
        p.put(DASHSCOPE_CN,"fixture-not-a-key","deepseek-v4.1-flash-1214");
        p.save(null,DASHSCOPE_CN,ZH,TranslationSettings.BILINGUAL,true);
        TranslationSettings s=TranslationSettings.load(null);
        for(String type:new String[]{"staged-token","staged-token-partial","staged-token-twice"}){
            calls.clear();kind=type;
            seed(dir,kind,s,false);
            arrived=new CountDownLatch(1);release=new CountDownLatch(0);
            try(CaptionTranslator t=new CaptionTranslator(dir)){
                t.setTrack(kind,"asr",CUES,s,30000);
                spin(t,1);
                boolean good=type.equals("staged-token");
                int count=good?5:type.endsWith("partial")?2:3;
                check(calls.size()==count,"budget recovery request count "+type+" "+calls.size());
                check(t.displayAt(6200).translation.equals(good?"来核实结果":BASE[2]),"truncated replacement "+type);
                if(good) {
                    t.setTrack(kind,"asr",CUES,s,30000);spin(t,1);
                    check(calls.size()==count,"replay paid for recovery");
                }
            }
        }
        System.out.println("Empty reasoning-only length stop recovered once, partial and second length stops discarded.");
    }
    private static void linkedSource(TranslationSettings.Provider provider)throws Exception {
        calls.clear();
        kind="source-pair";
        List<CaptionCue> many=new java.util.ArrayList<>();
        for(int i=0;i<16;i++)many.add(new CaptionCue(i*2100,i*2100+2000,"Line "+i));
        TranslationSettings s=profile(provider,true);
        java.util.BitSet ids=new java.util.BitSet();ids.set(0,16);
        String[] received=new String[16];
        try {
            new TranslationService(many).stream(s,TranslationService.transcript(many,0,16),ids,0,(i,t)->received[i]=t);
            throw new AssertionError("Accepted rows from a different source");
        } catch(TranslationService.IncompleteReply expected) {}
        for(int i=0;i<16;i++) {
            boolean skip=i==2||i==4||i==6;
            check(skip?received[i]==null:("译文"+i).equals(received[i]),"row association "+i);
        }
        check(calls.size()==1&&calls.get(0).closed,"partial draft cleanup");
        check(ids.cardinality()==16,"caller request must stay immutable");
    }
    private static void opening(File dir,boolean slow)throws Exception{
        TranslationSettings s=profile(DASHSCOPE_CN,false);
        String id="opening-"+slow;
        calls.clear();kind="landing";arrived=new CountDownLatch(1);release=new CountDownLatch(1);
        List<CaptionCue> lines=java.util.Arrays.asList(new CaptionCue(900,3150,"Start now."),
                new CaptionCue(3150,5100,"Keep going."));
        try(CaptionTranslator t=new CaptionTranslator(dir)){
            t.setTrack(id,"asr",lines,s,8000);
            for(int i=0;i<200&&arrived.getCount()>0;i++){t.displayAt(800);Thread.sleep(5);}
            check(arrived.getCount()==0,"did not prefetch during preroll");
            check(t.displayAt(930,1,null,true).source.isEmpty(),"cue locked while waiting for video");
            Thread.sleep(205); // Only loading the video, no caption has been presented.
            check(t.displayAt(930,1,null,true).source.isEmpty(),"preroll expired on a stopped clock");
            check(t.displayAt(930).source.isEmpty(),"buffering consumed the opening grace period");
            if(slow) {
                Thread.sleep(230);
                check(t.displayAt(1160).source.equals("Start now."),"missing original when first reply is late");
            }
            release.countDown();
            for(int i=0;i<200&&t.debugInfo().translated!=2;i++)Thread.sleep(5);
            check(t.debugInfo().translated==2&&calls.size()==1,"extra translation request");
            CaptionTranslator.Frame f=t.displayAt(slow?1320:1030);
            check(f.source.equals("Start now.") && f.translation.equals(slow?"":"出发吧。"),
                    "missing first bilingual line or rewriting a visible original");
            check(t.displayAt(1900).translation.equals(f.translation),"first screen changed");
            check(t.displayAt(3190).translation.equals("接着向前走。"),"missed natural handoff");
        }finally{release.countDown();}
    }
    // The full bilingual setting should survive a normal first draft latency, even
    // when the video and the initial request start together. Never revise a shown cue.
    private static void fullOpening(File dir,int available,float speed,boolean expires)throws Exception{
        TranslationSettings s=profile(DASHSCOPE_CN,true);
        calls.clear();kind="landing";arrived=new CountDownLatch(1);release=new CountDownLatch(1);
        List<CaptionCue> lines=java.util.Arrays.asList(new CaptionCue(0,available,"Start now."),
                new CaptionCue(available,available+2300,"Keep going."));
        try(CaptionTranslator t=new CaptionTranslator(dir)){
            t.setTrack("begin-"+available+"-"+speed+"-"+expires,"manual",lines,s,8000);
            for(int i=0;i<200&&arrived.getCount()>0;i++){t.displayAt(0,speed,null,true);Thread.sleep(5);}
            check(arrived.getCount()==0,"first request not in flight");
            check(t.displayAt(0,speed,null,false).source.isEmpty(),"wait did not start on first playable tick");
            boolean room=available/speed>=2000;
            Thread.sleep(255);
            CaptionTranslator.Frame first=t.displayAt((long)(255*speed),speed,null,false);
            check(first.source.isEmpty()==room,"a first draft can still arrive with reading time left");
            if(room){
                Thread.sleep(300);
                check(t.displayAt(555,speed,null,false).source.isEmpty(),"premature source-only lock");
                if(expires) {
                    Thread.sleep(285);
                    check(t.displayAt(840,speed,null,false).source.equals("Start now."),"unbounded empty screen");
                }
            }
            release.countDown();
            for(int i=0;i<200&&t.debugInfo().translated!=2;i++)Thread.sleep(5);
            check(t.debugInfo().translated==2&&calls.size()==1,"first reply not reusable");
            int at=room?(expires?940:660):(int)(320*speed);
            CaptionTranslator.Frame firstShown=t.displayAt(at,speed,null,false);
            String text=room&&!expires?"出发吧。":"";
            check(firstShown.source.equals("Start now.")&&text.equals(firstShown.translation),
                    "missing first pair or changed an already visible original");
            check(text.equals(t.displayAt(at,speed,null,false).translation),"pause changed first caption");
            // Match real advancing ticks. A single >1500 ms jump means seek, not playback.
            for (long pos=at+100;pos<available-100;pos+=100)
                check(text.equals(t.displayAt(pos,speed,null,false).translation),"intermediate screen changed");
            check(text.equals(t.displayAt(available-100,speed,null,false).translation),"mid-sentence edit");
            check(t.displayAt(available+20,speed,null,false).translation.equals("接着向前走。"),"lost second cue");
        }finally{release.countDown();}
    }

    private static void delayedCache(File dir,boolean pause) throws Exception {
        TranslationSettings s=profile(DASHSCOPE_CN,true);
        CountDownLatch entered=new CountDownLatch(1),allowCache=new CountDownLatch(1);
        File delayed=new File(dir,"slower-storage-"+pause) {
            @Override public boolean isDirectory() {
                entered.countDown();
                try { if(!allowCache.await(4,TimeUnit.SECONDS))throw new AssertionError("disk fixture"); }
                catch(InterruptedException e){Thread.currentThread().interrupt();return false;}
                return super.isDirectory();
            }
        };
        calls.clear();kind="landing";arrived=new CountDownLatch(1);release=new CountDownLatch(1);
        List<CaptionCue> cues=java.util.Arrays.asList(new CaptionCue(0,2400,"Start now."),
                new CaptionCue(2400,5100,"Keep going."));
        try(CaptionTranslator t=new CaptionTranslator(delayed)){
            t.setTrack("open-"+pause,"manual",cues,s,5200);
            check(entered.await(2,TimeUnit.SECONDS),"cache reader not entered");
            check(t.displayAt(0).source.isEmpty(),"locked before storage returned");
            if(pause)t.pause();
            Thread.sleep(180);
            allowCache.countDown();
            if(pause){
                Thread.sleep(250);
                check(calls.isEmpty(),"prefetched after pause");
                return;
            }
            check(arrived.await(450,TimeUnit.MILLISECONDS),"idle after cache miss until next player poll");
            check(t.displayAt(210).source.isEmpty(),"disk consumed the first draft's entire deadline");
            Thread.sleep(615);
            check(t.displayAt(830).source.isEmpty(),"locked while first packet could still be read comfortably");
            release.countDown();
            for(int i=0;i<150&&t.debugInfo().translated<2;i++)Thread.sleep(4);
            check(t.displayAt(905).translation.equals("出发吧。"),"no first bilingual screen after slow cache");
        }finally{allowCache.countDown();release.countDown();}
    }

    public static void main(String[] args)throws Exception{
        URL.setURLStreamHandlerFactory(protocol->!"https".equals(protocol)?null:new URLStreamHandler(){
            protected URLConnection openConnection(URL u){return new Request(u);}
        });
        TranslationAccount.selected=TranslationSettings.Identity.signed("Fixture","one@example.invalid",null,null);
        File dir=java.nio.file.Files.createTempDirectory(new File(args[0]).toPath(),"flow").toFile();
        opening(dir,false);opening(dir,true);
        delayedCache(dir,false);delayedCache(dir,true);
        fullOpening(dir,2400,1,false);fullOpening(dir,2400,1,true);
        fullOpening(dir,1100,1,false);fullOpening(dir,2400,2,false);
        thinkingBudget(dir);
        staged(dir,DASHSCOPE_CN,true);staged(dir,GEMINI,true);staged(dir,DASHSCOPE_CN,false);
        upgradeThroughPlayer(dir);
        linkedSource(DASHSCOPE_CN);linkedSource(GEMINI);
        run(dir,DASHSCOPE_CN);run(dir,GEMINI);
        TranslationSettings s=profile(DASHSCOPE_INTL,true);
        for(String how:new String[]{"none","bad","length","eof","truncated","refused","context"}){
            calls.clear();kind=how;seed(dir,how,s,false);
            try(CaptionTranslator t=new CaptionTranslator(dir)){
                t.setTrack(how,"asr",CUES,s,30000);spin(t,1);
                check(t.displayAt(6100).translation.equals(BASE[2])&&calls.size()==1,"unsafe fallback "+how);
                if(how.equals("none")){
                    t.setTrack(how,"asr",CUES,s,30000);spin(t,1);
                    check(calls.size()==1,"empty review billed again");
                } else check(t.debugInfo().warning,"missing fallback reason "+how);
            }
        }
        kind="blocked";arrived=new CountDownLatch(1);release=new CountDownLatch(1);calls.clear();
        seed(dir,"cancel",s,false);
        try(CaptionTranslator t=new CaptionTranslator(dir)){
            t.setTrack("cancel","asr",CUES,s,30000);spin(t,0);
            TranslationSettings switched=profile(DASHSCOPE_INTL,false);
            seed(dir,"other",switched,false);
            t.setTrack("other","asr",CUES,switched,30000);release.countDown();spin(t,2);
            check(t.displayAt(6100).translation.equals(BASE[2]),"stale response escaped");
        }
        System.out.println("DashScope and Gemini review entry, full input, streaming, cache, interruption and fallback passed.");
    }
}
