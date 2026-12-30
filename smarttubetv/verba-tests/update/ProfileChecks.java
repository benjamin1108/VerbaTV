package dev.luma.verba.updates;

import java.io.*;
import java.net.*;
import java.util.*;
import java.util.concurrent.atomic.AtomicInteger;

/** Repeatable per-stream delays, independent of external RTT or throughput. */
public final class ProfileChecks {
    private static final int BLOCK = 256 * 1024;
    private static final byte[] DATA = DownloadChecks.bytes(13 * BLOCK);
    private static final class Limited implements Download.Network {
        final AtomicInteger opened = new AtomicInteger();
        final int perReadMs;
        final boolean intermittent;
        Limited(int perReadMs, boolean intermittent) {
            this.perReadMs = perReadMs;
            this.intermittent = intermittent;
        }
        @Override public Download.Reply get(URL url,int start,int end,int lane,Cancel token)throws IOException {
            int batch=opened.incrementAndGet();
            int size=end-start+1;
            InputStream slow = new FilterInputStream(new ByteArrayInputStream(DATA, start, size)) {
                int count;
                @Override public int read(byte[] b, int off, int len)throws IOException{
                    if(intermittent && batch==3 && count==32768)throw new SocketException("disconnected");
                    try{Thread.sleep(perReadMs);}catch(InterruptedException e){throw new InterruptedIOException();}
                    int n=super.read(b,off,Math.min(32768,len));
                    count+=n;
                    return n;
                }
            };
            return new Download.Reply(url,206,size,"bytes "+start+"-"+end+"/"+DATA.length,"identity",slow,()->{});
        }
    }
    private static long measure(ReleaseInfo r,int lanes,int delay,boolean loss)throws Exception {
        File cache=DownloadChecks.temp();
        List<Download.Status> log=new ArrayList<>();
        Limited net=new Limited(delay,loss);
        long start=System.nanoTime();
        File file=new Download(r,net,BLOCK,lanes,10).fetch(cache,new Cancel(),log::add);
        long elapsed=(System.nanoTime()-start)/1000000;
        DownloadChecks.require(Arrays.equals(DATA,java.nio.file.Files.readAllBytes(file.toPath())),"received bytes");
        DownloadChecks.require(log.size()<=6+elapsed/300,"throttle progress updates");
        DownloadChecks.require(net.opened.get()==13+(loss?1:0),"retry only failed part");
        Download.Status last=log.get(log.size()-1);
        DownloadChecks.require(last.bytes==DATA.length && last.retries==(loss?1:0),"accurate progress");
        if(elapsed>=1000)DownloadChecks.require(log.stream().anyMatch(s->s.bytesPerSec>0&&!s.verifying),"speed visibility");
        System.out.printf("Synthetic lanes=%d delayMs=%d drop=%b elapsedMs=%d bytes=%d retries=%d UI=%d%n",
                lanes,delay,loss,elapsed,last.bytes,last.retries,log.size());
        return elapsed;
    }
    public static void main(String[] args)throws Exception {
        ReleaseInfo r=DownloadChecks.info(2509,DATA);
        measure(r,4,0,false);
        long single=measure(r,1,24,false);
        long parallel=measure(r,4,24,false);
        DownloadChecks.require(parallel*1.5<single,"no material gain under per-stream throttling");
        measure(r,4,24,true);
        System.out.println("Stable, limited throughput and disconnected synthetic transfers passed.");
    }
}
