package dev.luma.verba.updates;

import java.io.*;
import java.net.*;
import java.nio.file.Files;
import java.security.MessageDigest;
import java.util.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;

/** No network, clock or Android account dependencies. All transfer input is synthetic. */
public final class DownloadChecks {
    static final int BLOCK=65536;
    static final byte[] DATA=bytes(11*BLOCK+137);
    static byte[] bytes(int length) {
        byte[] body=new byte[length];
        new Random(84).nextBytes(body);
        return body;
    }
    static String sha(byte[] data) throws Exception {
        StringBuilder h=new StringBuilder();
        for(byte b:MessageDigest.getInstance("SHA-256").digest(data))h.append(String.format("%02x",b&255));
        return h.toString();
    }
    static ReleaseInfo info(int code,byte[] data)throws Exception {
        String item="{'bytes':"+data.length+",'sha256':'"+sha(data)+"'}";
        return ReleaseInfo.parse("{'packageName':'dev.luma.verba.smarttv','versionName':'0.3.8','versionCode':"+code+
            ",'artifacts':{'universal':"+item+",'armeabi-v7a':"+item+",'arm64-v8a':"+item+"}}",new String[]{"armeabi-v7a"});
    }
    static void require(boolean b,String why) {if(!b)throw new AssertionError(why);}
    interface Attempt {void run()throws Exception;}
    static void rejects(Attempt a,String reason)throws Exception {
        try{a.run();throw new AssertionError("accepted "+reason);}catch(IOException expected){}
    }
    static File temp()throws IOException { return Files.createTempDirectory("verba-test").toFile(); }
    static final class Fake implements Download.Network {
        final List<Integer> blocks=Collections.synchronizedList(new ArrayList<>());
        final AtomicInteger total=new AtomicInteger(), open=new AtomicInteger(), peak=new AtomicInteger(), full=new AtomicInteger();
        final AtomicBoolean failed=new AtomicBoolean();
        final String mode;
        final CountDownLatch entered=new CountDownLatch(1),unblock=new CountDownLatch(1);
        byte[] data=DATA;
        int pause;
        Fake(String mode){this.mode=mode;}
        @Override public Download.Reply get(URL url,int from,int to,int lane,Cancel token)throws IOException {
            token.check();
            int request=total.incrementAndGet();
            boolean range=from>=0;
            if(range)blocks.add(from/BLOCK);
            else full.incrementAndGet();
            require(lane>=0 && lane<4,"unbounded lane");
            if(mode.equals("disconnect") && from==BLOCK && failed.compareAndSet(false,true))throw new SocketException();
            if(mode.equals("interrupt") && from>=BLOCK)throw new SocketTimeoutException();
            if(mode.equals("busy") && from>=BLOCK){
                entered.countDown();
                token.add(unblock::countDown);
                try {unblock.await(4,TimeUnit.SECONDS);} catch(InterruptedException e){throw new InterruptedIOException();}
                token.check();
            }
            int status=range?206:200;
            if(mode.equals("partialThenIgnored") && request==1)status=200;
            if(mode.equals("noRange") || (mode.equals("mid200") && request>1))status=200;
            if(range && mode.equals("rejectRange"))status=416;
            if(mode.equals("denied"))status=403;
            if(mode.equals("throttle"))status=429;
            if(mode.equals("expired") && url.getHost().equals("release-assets.githubusercontent.com"))status=403;
            if(mode.equals("html"))status=200;
            if(status!=206){from=0;to=data.length-1;}
            int len=to-from+1;
            String contentRange=status==206?"bytes "+from+"-"+to+"/"+data.length:null;
            if(mode.equals("shift"))contentRange="bytes "+(from+1)+"-"+(to+1)+"/"+data.length;
            if(mode.equals("wrongTotal"))contentRange="bytes "+from+"-"+to+"/"+(data.length+1);
            if(mode.equals("noHeader"))contentRange=null;
            if(mode.equals("multipart"))contentRange="bytes 0-5/10, 8-9/10";
            if(mode.equals("huge"))contentRange="bytes 0-999999999999999999999999999999/1";
            if(mode.equals("negative"))contentRange="bytes -1-3/4";
            byte[] body=Arrays.copyOfRange(data,from,to+1);
            if(mode.equals("corrupt") || mode.equals("html"))body[0]^=1;
            if((mode.equals("partialThenIgnored") && request==1)||mode.equals("short") || (mode.equals("eofOnce") && failed.compareAndSet(false,true)))body=Arrays.copyOf(body,len-1);
            if(mode.equals("long"))body=Arrays.copyOf(body,len+1);
            String encoding=mode.equals("encoded")?"gzip":"identity";
            long declared=mode.equals("badLength")?len+2:len;
            int n=open.incrementAndGet();peak.accumulateAndGet(n,Math::max);
            if(pause>0)try{Thread.sleep(pause);}catch(InterruptedException ex){throw new InterruptedIOException();}
            return new Download.Reply(new URL("https://release-assets.githubusercontent.com/asset"),status,declared,
                    contentRange,encoding,new ByteArrayInputStream(body),open::decrementAndGet);
        }
    }
    static File run(Fake f,File dir,ReleaseInfo r,Cancel token,List<Download.Status> events)throws IOException{
        File file=new Download(r,f,BLOCK,4,1).fetch(dir,token,events::add);
        require(f.open.get()==0,"leaked response");
        require(Arrays.equals(Files.readAllBytes(file.toPath()),f.data),"bad bytes");
        return file;
    }
    static void exercise()throws Exception{
        ReleaseInfo r=info(2509,DATA);
        require(r.asset.equals("Verba-TV-armeabi-v7a.apk"),"arm32");
        Fake stable=new Fake("ok");stable.pause=17;
        List<Download.Status> events=new ArrayList<>();
        run(stable,temp(),r,new Cancel(),events);
        require(stable.peak.get()>=2 && stable.peak.get()<=4,"bounded parallelism");
        require(stable.blocks.size()==12 && new HashSet<>(stable.blocks).size()==12,"missing or duplicated range");
        require(events.get(events.size()-1).verifying,"verification");
        for(String mode:new String[]{"noRange","mid200","rejectRange","disconnect","eofOnce","expired"}){
            Fake f=new Fake(mode);
            List<Download.Status> log=new ArrayList<>();
            run(f,temp(),r,new Cancel(),log);
            if(mode.equals("mid200")||mode.equals("rejectRange"))require(f.full.get()==1,"safe fallback "+mode);
            if(mode.equals("noRange"))require(f.total.get()==1,"reuse original 200");
            if(mode.equals("disconnect")||mode.equals("eofOnce"))require(log.stream().anyMatch(e->e.retries>0),"retry events");
            require(f.total.get()<=26,"retry loop");
        }
        for(String mode:new String[]{"corrupt","html","denied","throttle","short","long","shift","wrongTotal",
                "negative","huge","multipart","noHeader","encoded","badLength"}){
            Fake f=new Fake(mode);File dir=temp();
            rejects(()->run(f,dir,r,new Cancel(),new ArrayList<>()),mode);
            require(f.open.get()==0,"leak "+mode);
            require(f.total.get()<=(mode.equals("corrupt")?12:3),"permanent failure retry storm "+mode);
            if(mode.equals("corrupt")||mode.equals("html")){
                Fake clean=new Fake("ok");run(clean,dir,r,new Cancel(),new ArrayList<>());
                require(clean.blocks.size()==12,"poisoned checkpoint");
            }
        }
        Fake stopped=new Fake("busy");Cancel cancel=new Cancel();File dir=temp();
        FutureTask<Void> task=new FutureTask<>(()->{rejects(()->run(stopped,dir,r,cancel,new ArrayList<>()),"cancel");return null;});
        new Thread(task).start();
        require(stopped.entered.await(2,TimeUnit.SECONDS),"workers not started");
        cancel.cancel();
        task.get(1,TimeUnit.SECONDS);
        require(stopped.open.get()==0,"cancel leaks");
        Fake resumed=new Fake("ok");run(resumed,dir,r,new Cancel(),new ArrayList<>());
        require(!resumed.blocks.contains(0) && resumed.blocks.size()==11,"lost checkpoint");
        File partial=temp();
        rejects(()->run(new Fake("interrupt"),partial,r,new Cancel(),new ArrayList<>()),"interrupted resume");
        Fake ignored=new Fake("partialThenIgnored");
        run(ignored,partial,r,new Cancel(),new ArrayList<>());
        require(ignored.full.get()==1,"a truncated full fallback must restart from zero");
        Fake cached=new Fake("ok");run(cached,dir,r,new Cancel(),new ArrayList<>());
        require(cached.total.get()==0,"re-download after verification");
        Fake next=new Fake("ok");run(next,dir,info(2510,DATA),new Cancel(),new ArrayList<>());
        require(next.blocks.size()==12,"new version must not mix with old");
        byte[] changed=DATA.clone();changed[1]^=1;
        Fake edited=new Fake("ok");edited.data=changed;
        run(edited,dir,info(2510,changed),new Cancel(),new ArrayList<>());
        require(edited.blocks.size()==12,"digest change");
        File broken=temp();
        rejects(()->run(new Fake("interrupt"),broken,r,new Cancel(),new ArrayList<>()),"persistent timeout");
        Fake recover=new Fake("ok");run(recover,broken,r,new Cancel(),new ArrayList<>());
        require(!recover.blocks.contains(0),"recovery downloads previous bytes");
        Cancel before=new Cancel();before.cancel();Fake unused=new Fake("ok");
        rejects(()->run(unused,temp(),r,before,new ArrayList<>()),"early cancel");
        require(unused.total.get()==0,"early cancel started network");
        rejects(()->run(new Fake("ok"),File.createTempFile("not-directory","bad"),r,new Cancel(),new ArrayList<>()),"storage");
    }
    public static void main(String[] args)throws Exception {
        exercise();
        System.out.println("Range, single-stream fallback, bounds, integrity, cancellation, expiry and resume checks passed.");
    }
}
