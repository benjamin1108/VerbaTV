package dev.luma.verba.updates;

import java.util.Locale;

final class UpdateDisplay {
    private UpdateDisplay() {}

    static String amount(long bytes) {
        if (bytes < 1024) return bytes + " B";
        if (bytes < 1048576) return bytes / 1024 + " KiB";
        return String.format(Locale.US, "%.1f MiB", bytes / 1048576d);
    }

    static String speed(Download.Status status) {
        if (status.verifying) return "正在校验文件和应用签名…";
        if (status.bytes == status.total) return "正在保存安装包…";
        if (status.bytesPerSec == 0) return status.bytes == 0 ? "正在连接 GitHub…" : "正在计算速度…";
        String rate = amount(status.bytesPerSec) + "/s";
        if (status.bytesPerSec < 1024 || status.bytes - status.saved < 65536) return rate + "    ·    正在估算剩余时间";
        long seconds = (status.total - status.bytes + status.bytesPerSec - 1) / status.bytesPerSec;
        String eta;
        if (seconds >= 3600) eta = (seconds / 3600) + " 小时" + suffix((seconds % 3600) / 60, "分");
        else if (seconds >= 60) eta = (seconds / 60) + " 分" + suffix(seconds % 60, "秒");
        else eta = seconds + " 秒";
        return rate + "    ·    预计还需 " + eta;
    }

    private static String suffix(long value, String unit) {
        return value == 0 ? "" : " " + value + " " + unit;
    }

    static String detail(Download.Status status) {
        String text = amount(status.bytes) + "  /  " + amount(status.total);
        if (status.retries > 0) return text + "    ·    已重试 " + status.retries + " 次";
        if (status.saved > 0) return text + "    ·    已恢复 " + amount(status.saved);
        return text;
    }
}
