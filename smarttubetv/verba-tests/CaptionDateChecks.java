package dev.luma.youtubetv;

import static dev.luma.youtubetv.CaptionPatchChecks.check;

public final class CaptionDateChecks {
    private static void same(String en,String zh) {
        check(CaptionReview.sameNumbers(en,zh),"calendar-equivalent facts rejected: "+en+" / "+zh);
        check(CaptionReview.validate(new CaptionCue(0,2200,en),"初翻待校",zh)!=null,"validation rejected "+en);
    }
    private static void different(String en,String zh) {
        check(!CaptionReview.sameNumbers(en,zh),"different calendar facts accepted: "+en+" / "+zh);
        check(CaptionReview.validate(new CaptionCue(0,2200,en),"初翻待校",zh)==null,"unsafe patch "+zh);
    }
    public static void main(String[] args) {
        same("of March 2018,","2018年3月，");
        same("returned in November","于11月返回");
        same("on October the 4th,","于10月4日，");
        same("released on April 2nd, 1976","1976 年 4 月 2 号发布");
        same("By 7 December 1999, 40%","截至1999年12月7日，有40%");
        same("May 8, then June 12.","5月8日，然后是6月12日。");
        same("A sale in early May","5月初的交易");
        same("for 5 people in February 2020","为5个人，时间是2020年2月");
        same("first item on Sept. 3rd","9月3日的第一项");
        same("They may take 3 hours.","他们可能要花3小时。");
        same("We march in groups of 4.","我们4人一组行进。");
        different("in November","12月");
        different("in November","约11人");
        different("in November","到了那时");
        different("of March 2018","2018年4月");
        different("on October the 4th,","4月10日");
        different("on April 2, 1976","1976年4月3日");
        different("in March 2018, 5 low points","2018年3月，有6个低点");
        different("on May 4 and October 1","10月1日和5月4日");
        different("They may return.","他们5月会回来。");
        different("They march together.","他们3月一起走。");
        different("12.4% on 6 February 1980","1980年2月6日为12.4");
        different("in late August","8个月后");
        different("in June 2019","2019年6台");
        System.out.println("Calendar equivalence, unrelated quantities, ambiguous modal verbs and changed dates passed.");
    }
}
