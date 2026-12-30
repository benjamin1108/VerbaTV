package dev.luma.verba.updates;

import java.io.IOException;
import java.net.SocketTimeoutException;
import java.net.UnknownHostException;
import javax.net.ssl.SSLException;

/** Only messages we created are suitable for display. HTTP exceptions can contain signed URLs. */
final class UpdateError extends IOException {
    UpdateError(String message) { super(message); }

    static UpdateError http(int status) {
        String hint = status == 429 ? "请求过多，请稍后再试" :
                status == 404 ? "文件尚未就绪，请稍后再试" :
                status == 403 ? "访问被拒绝，请重新检查更新" : "请稍后重试";
        return new UpdateError("GitHub 返回 " + status + "，" + hint);
    }

    static String describe(Throwable error, boolean checking) {
        if (error instanceof UpdateError) return error.getMessage();
        if (error instanceof UnknownHostException) return "无法解析 GitHub 域名，请检查电视网络";
        if (error instanceof SocketTimeoutException)
            return checking ? "连接 GitHub 超时，请检查网络后重试" : "下载超时，重试可继续下载";
        if (error instanceof SSLException) return "安全连接失败，请检查电视时间和网络";
        return checking ? "无法读取 GitHub 更新信息，请稍后重试" : "下载中断，请检查网络和可用空间后重试";
    }
}
