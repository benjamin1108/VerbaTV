package dev.luma.youtubetv;

import java.text.Normalizer;
import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Check a proposed line, never move numbers between cues or generate a replacement. */
final class CaptionQuantities {
    private CaptionQuantities() {}

    // Use a unit only where the amount is explicit. A frame count is not a
    // frame rate. Magnitude and case are significant in storage and bandwidth.
    private static final String[] TYPES = {
        "(?i:fps|frames?\\s+(?:per\\s+second|/\\s*s))|[帧幀]\\s*/\\s*秒",
        "(?i:hertz|hz)|赫兹|赫茲",
        "(?i:kilohertz|khz)|千赫兹|千赫茲",
        "(?i:megahertz|mhz)|兆赫兹|兆赫茲",
        "(?i:gigahertz|ghz)|吉赫兹|吉赫茲",
        "(?i:milliseconds?|ms)|毫秒",
        "(?i:seconds?|secs?)|秒",
        "(?i:minutes?|mins?)|分钟|分鐘",
        "(?i:hours?|hrs?)|小时|小時",
        "(?i:kilograms?|kg)|公斤|千克",
        "(?i:kilomet(?:er|re)s?|km)|公里|千米",
        "MB|(?i:megabytes?)|兆字节|兆字節",
        "GB|(?i:gigabytes?)|吉字节|吉字節",
        "Mb|(?i:megabits?)|兆比特",
        "Gb|(?i:gigabits?)|吉比特",
        "Mbps|Mb/s|(?i:megabits? per second)",
        "Gbps|Gb/s|(?i:gigabits? per second)"
    };
    private static final Pattern AMOUNT=Pattern.compile("[0-9]+(?:\\.[0-9]+)?");
    private static final Pattern[] suffixes=compile();
    private static final Pattern SEQUENCE=Pattern.compile(
            "(?i)\\b(?:from|to|then|before|after|between|until|versus|vs|first|last|earlier|later|next|respectively)\\b"
            + "|之前|之后|然后|随后|分别|依次|变为|变成|至|到|先.+再|[%‰<>≤≥≈$€£¥+−–—-]");

    private static Pattern[] compile() {
        Pattern[] result=new Pattern[TYPES.length];
        for(int i=0;i<result.length;i++) result[i]=Pattern.compile("\\s*(?:"+TYPES[i]+")(?![A-Za-z0-9/])");
        return result;
    }

    private static int unit(String s,int start,int end) {
        if(start>=2 && s.startsWith("每秒",start-2) && (s.startsWith("帧",end)||s.startsWith("幀",end)))return 0;
        for(int i=0;i<suffixes.length;i++) if(suffixes[i].matcher(s).region(end,s.length()).lookingAt())return i;
        return -1;
    }

    private static final class Facts {
        final List<String> pairs=new ArrayList<>();
        final HashSet<Integer> kinds=new HashSet<>();
        boolean complete=true;
        Facts(String text) {
            Matcher values=AMOUNT.matcher(text);
            while(values.find()) {
                int index=values.start();
                int kind=unit(text,index,values.end());
                char before=index==0?' ':text.charAt(index-1);
                if(kind<0 || before=='.'|| before=='/' || before==',' || before==':' ||
                        before>='a' && before<='z' || before>='A' && before<='Z') complete=false;
                kinds.add(kind);
                pairs.add(kind+"/"+values.group());
            }
        }
        boolean distinct(){return complete && pairs.size()>=2 && pairs.size()==kinds.size();}
    }

    static boolean compatible(String source,String candidate) {
        boolean ordered=CaptionReview.sameNumbers(source,candidate);
        if(!AMOUNT.matcher(source).find()) return ordered;
        String a=Normalizer.normalize(source,Normalizer.Form.NFKC);
        String b=Normalizer.normalize(candidate,Normalizer.Form.NFKC);
        Facts en=new Facts(a);
        if(!en.complete || en.pairs.isEmpty())return ordered;
        Facts out=new Facts(b);
        // Preserve the existing rules for dates, percentages, ambiguous units,
        // labels and untranslated languages. Reject explicit unit swaps even
        // when the numeric sequence itself stayed in order.
        if(!out.complete || out.pairs.size()!=en.pairs.size())return ordered;
        if(ordered)return en.pairs.equals(out.pairs);
        if(!en.distinct()||!out.distinct()||SEQUENCE.matcher(a).find()||SEQUENCE.matcher(b).find())return false;
        return new HashSet<>(en.pairs).equals(new HashSet<>(out.pairs));
    }
}
