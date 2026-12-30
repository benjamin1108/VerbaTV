package dev.luma.verba.updates;
import java.io.*;
import java.net.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;

public final class CheckDeadlineChecks {
    public static void main(String[]args)throws Exception{
        CountDownLatch release=new CountDownLatch(1),entered=new CountDownLatch(1);
        AtomicInteger starts=new AtomicInteger();
        UpdateChecks check=new UpdateChecks(token->{
            int n=starts.incrementAndGet();entered.countDown();
            if(n==1)while(release.getCount()>0){
                try{release.await(2,TimeUnit.SECONDS);}catch(InterruptedException ignored){}
            }
            return "ok";
        },280);
        long started=System.nanoTime();
        FutureTask<String> job=new FutureTask<>(check::read);
        new Thread(job).start();
        if(!entered.await(1,TimeUnit.SECONDS))throw new AssertionError("not started");
        try{check.read();throw new AssertionError("no deadline");}catch(SocketTimeoutException expected){}
        try{job.get(1,TimeUnit.SECONDS);throw new AssertionError("hung check completed");}
        catch(ExecutionException e){if(!(e.getCause() instanceof SocketTimeoutException))throw e;}
        if(starts.get()!=1 || (System.nanoTime()-started)/1000000>900)throw new AssertionError("check queue");
        if(!"ok".equals(check.read()) || starts.get()!=2)throw new AssertionError("blocked retry");
        release.countDown();
        UpdateChecks failure=new UpdateChecks(t->{throw new IOException("test");},1000);
        try{failure.read();throw new AssertionError("ignored error");}catch(IOException expected){}
        CountDownLatch in=new CountDownLatch(1),aborted=new CountDownLatch(1);
        UpdateChecks pending=new UpdateChecks(token->{token.add(aborted::countDown);in.countDown();try{aborted.await(2,TimeUnit.SECONDS);}catch(InterruptedException ignored){}return "ignore";},5000);
        FutureTask<String> cancel=new FutureTask<>(pending::read);
        new Thread(cancel).start();
        if(!in.await(1,TimeUnit.SECONDS))throw new AssertionError();
        cancel.cancel(true);
        if(!aborted.await(600,TimeUnit.MILLISECONDS))throw new AssertionError("cancel did not reach transport");
        System.out.println("Overall check timeout including blocked DNS, coalescing, cancellation, retry and error checks passed.");
    }
}
