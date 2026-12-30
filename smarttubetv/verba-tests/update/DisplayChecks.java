package dev.luma.verba.updates;

import java.io.IOException;
import java.net.SocketTimeoutException;

public final class DisplayChecks {
    static void require(boolean pass){if(!pass)throw new AssertionError();}
    public static void main(String[]args){
        int mib=1024*1024;
        Download.Status tiny=new Download.Status(1024,62*mib,0,0,412,false);
        String text=UpdateDisplay.speed(tiny);
        require(!text.contains("0 KiB/s")&&!text.contains("分钟")&&!text.contains("还需"));
        require(UpdateDisplay.speed(new Download.Status(mib,62*mib,0,0,1024,false)).contains("小时"));
        String normal=UpdateDisplay.speed(new Download.Status(2*mib,62*mib,0,0,mib,false));
        require(normal.contains("1.0 MiB/s")&&normal.contains("1 分")&&!normal.contains("0 秒"));
        String resumed=UpdateDisplay.detail(new Download.Status(500000,62*mib,0,500000,0,false));
        require(resumed.contains("已恢复"));
        require(UpdateDisplay.detail(new Download.Status(mib,62*mib,2,0,mib,false)).contains("重试 2 次"));
        require(UpdateDisplay.speed(new Download.Status(mib,mib,0,0,0,true)).contains("校验"));
        require(!UpdateError.describe(new IOException("https://secret?token=test"),false).contains("secret"));
        require(UpdateError.describe(new SocketTimeoutException(),true).contains("超时"));
        require(UpdateError.describe(UpdateError.http(403),false).contains("403"));
        System.out.println("Progress, speed, ETA, resume, retry, verification and error redaction passed.");
    }
}
