package dev.luma.verba.updates;
import java.io.*;
import java.net.*;
import java.util.concurrent.*;
import java.util.concurrent.atomic.*;

public final class ManifestChecks {
    static void check(boolean b,String why){if(!b)throw new AssertionError(why);}
    static String item="{'bytes':1032,'sha256':'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad'}";
    static String raw="{'packageName':'dev.luma.verba.smarttv','versionName':'0.3.8','versionCode':2509,"+
            "'artifacts':{'arm64-v8a':"+item+",'universal':"+item+",'armeabi-v7a':"+item+"}}";
    static void bad(String text)throws Exception{
        try{ReleaseInfo.parse(text,false);throw new AssertionError("accepted invalid manifest");}catch(IOException expected){}
    }
    public static void main(String[]args)throws Exception{
        bad(raw.replace("2509","4294969805"));
        bad(raw.replace("1032","4294968328"));
        bad(raw.replace("1032","1032.9"));
        bad(raw.replace("2509","-1"));
        check(!ReleaseInfo.trusted(new URL(ReleaseInfo.ROOT+"../other")),"escaped path");
        check(!ReleaseInfo.trusted(new URL("https://github.com:444/benjamin1108/VerbaTV/releases/")),"unexpected port");
        check(!ReleaseInfo.trusted(new URL("https://acc@release-assets.githubusercontent.com/a")),"credentials");
        check(ReleaseInfo.parse(raw,new String[]{"armeabi-v7a"}).asset.endsWith("armeabi-v7a.apk"),"v7a");
        check(ReleaseInfo.parse(raw,new String[]{"arm64-v8a","armeabi-v7a"}).asset.endsWith("arm64-v8a.apk"),"v8a");
        check(ReleaseInfo.parse(raw,new String[]{"x86"}).asset.endsWith("universal.apk"),"x86");
        check(ReleaseInfo.parse(raw,new String[0]).asset.endsWith("universal.apk"),"unknown");
        check(ReleaseInfo.parse(raw.replace("armeabi-v7a","old"),new String[]{"armeabi-v7a"}).asset.endsWith("universal.apk"),"legacy");
        System.out.println("Strict numeric fields, trusted paths, ABI and legacy manifest checks passed.");
    }
}
