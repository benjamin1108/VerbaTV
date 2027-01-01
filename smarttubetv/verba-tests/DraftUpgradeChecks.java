package dev.luma.youtubetv;

import java.io.*;
import java.nio.file.*;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.util.*;
import org.json.*;
import static dev.luma.youtubetv.CaptionPatchChecks.check;

/** Seed the exact 0.3.12 storage format without writing any real profile key. */
public final class DraftUpgradeChecks {
    static void field(MessageDigest h,String text) {
        byte[] b=(text==null?"":text).getBytes(StandardCharsets.UTF_8);
        for(int shift:new int[]{24,16,8,0})h.update((byte)(b.length>>>shift));
        h.update(b);
    }
    static String digest(String... fields)throws Exception {
        MessageDigest h=MessageDigest.getInstance("SHA-256");
        for(String s:fields)field(h,s);
        return HexFormat.of().formatHex(h.digest());
    }
    static Path oldJournal(File dir,String video,String kind,TranslationSettings s,
                           List<CaptionCue> cues,String[] translations,boolean proof)throws Exception{
        List<String> parts=new ArrayList<>(Arrays.asList(proof?"global-groups-v2":"timed-draft-v2",s.accountId,
                video,kind,s.endpoint,s.model,s.targetLanguage));
        StringBuilder lines=new StringBuilder();
        for(int i=0;i<cues.size();i++) {
            CaptionCue c=cues.get(i);
            if(proof){
                parts.add(c.text);
                parts.add(c.startMs+"/"+c.speechEndMs+"/"+c.breakBefore+"/"+c.estimated);
                if(c.left!=null)parts.add(c.left.text+"/"+c.right.startMs);
                lines.append('\n').append(new JSONArray().put(i).put(i).put("旧精校"+i)
                        .put(digest(i+"/"+i,translations[i])).put(false));
            }else lines.append('\n').append(new JSONArray().put(digest(c.text.trim().replaceAll("\\s+"," ")))
                    .put(c.startMs).put(translations[i]));
        }
        Path file=dir.toPath().resolve(digest(parts.toArray(new String[0]))+".cues");
        Files.writeString(file,lines.toString());
        return file;
    }
    public static void main(String[] args)throws Exception {
        TranslationAccount.selected=TranslationSettings.Identity.signed("Fixture","one@example.invalid",null,null);
        TranslationSettings s=CaptionPatchFlowChecks.profile(TranslationSettings.Provider.DASHSCOPE_CN,true);
        File dir=Files.createTempDirectory(Path.of(args[0]),"upgrade").toFile();
        List<CaptionCue> c=Arrays.asList(new CaptionCue(0,2100,"First, we wait."),
                new CaptionCue(2100,4300,"Then, we leave."));
        String[] wrong={"然后我们离开。","然后我们离开。"};
        Path old=oldJournal(dir,"scene","manual",s,c,wrong,false);
        Path proof=oldJournal(dir,"scene","manual",s,c,wrong,true);
        byte[] before=Files.readAllBytes(old),content=Files.readAllBytes(proof);
        check(CaptionCache.open(dir,"scene","manual",s,c,true).readProofs(wrong).size()==2,"v2 proof fixture unreadable");
        CaptionCache journal=CaptionCache.open(dir,"scene","manual",s,c);
        check(Arrays.equals(new String[2],journal.read(2)),"warm start reused old look-ahead error");
        check(journal.append(0,"先等一下")&&journal.append(1,"然后离开"),"save new drafts");
        check(Arrays.equals(CaptionCache.open(dir,"scene","manual",s,c).read(2),
                new String[]{"先等一下","然后离开"}),"second open missed new draft");
        check(Arrays.equals(before,Files.readAllBytes(old))&&Arrays.equals(content,Files.readAllBytes(proof)),
                "upgrade purged old records");
        List<CaptionCue> changed=Arrays.asList(c.get(0),new CaptionCue(2100,4300,"Then, we stay."));
        check(CaptionCache.open(dir,"scene","manual",s,changed).read(2)[0]==null,"stale neighboring context");
        List<CaptionCue> shifted=Arrays.asList(new CaptionCue(110,2210,c.get(0).text),new CaptionCue(2210,4400,c.get(1).text));
        check("先等一下".equals(CaptionCache.open(dir,"scene","manual",s,shifted).read(2)[0]),"minor clock drift");
        List<CaptionCue> simultaneous=Arrays.asList(new CaptionCue(300,1300,"Ready."),new CaptionCue(300,1800,"Ready."));
        CaptionCache j=CaptionCache.open(dir,"speakers","manual",s,simultaneous);
        check(j.append(1,"准备好了")&&j.append(0,"就绪"),"parallel append");
        String[] restored=CaptionCache.open(dir,"speakers","manual",s,simultaneous).read(2);
        check(Arrays.equals(restored,new String[]{"就绪","准备好了"}),"different speakers collapsed");
        TranslationSettings again=TranslationSettings.load(null);
        check(s.accountId.equals(again.accountId)&&!s.superseded()&&s.model.equals(again.model)
                &&s.reviewEnabled==again.reviewEnabled&&s.mode.equals(again.mode),"profile changed");
        System.out.println("v2 manual draft and review migration, same-time identity, context and warm read passed.");
    }
}
