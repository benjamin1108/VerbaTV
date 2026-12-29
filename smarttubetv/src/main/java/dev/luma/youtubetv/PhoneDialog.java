package dev.luma.youtubetv;

import android.graphics.Bitmap;
import android.graphics.Typeface;
import android.os.Handler;
import android.os.Looper;
import android.os.SystemClock;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import com.google.zxing.BarcodeFormat;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;
import java.io.IOException;
import java.net.InetAddress;
import java.util.List;
import java.util.Locale;
import java.util.concurrent.Executor;
import static dev.luma.youtubetv.StudioUi.*;

final class PhoneDialog {
    interface Receive { void ready(TranslationSettings candidate, List<ModelInfo> models); }

    private final StudioUi ui;
    private final StudioDialogs.Sheet sheet;
    private final ImageView qr;
    private final TextView status, address, identity;
    private final Handler main = new Handler(Looper.getMainLooper());
    private final TranslationSettings original;
    private final Receive receive;
    private volatile boolean closed;
    private boolean stopped;
    private volatile ModelDirectory directory;
    private PhoneServer server;
    private PairingSession session;
    private TranslationSettings verified;
    private List<ModelInfo> models;

    PhoneDialog(StudioUi ui, StudioDialogs dialogs, TranslationSettings original, Executor worker,
                Runnable manual, Runnable cancelOrClear, Receive receive) {
        this.ui = ui;
        this.original = original;
        this.receive = receive;
        sheet = dialogs.new Sheet("手机扫码输入密钥", "", 740);
        LinearLayout columns = ui.strip();
        qr = new ImageView(ui.activity);
        qr.setBackground(ui.tile(WHITE, 12, 0));
        int pad = ui.dp(6);
        qr.setPadding(pad,pad,pad,pad);
        columns.addView(qr, new LinearLayout.LayoutParams(ui.dp(224),ui.dp(224)));
        LinearLayout info = ui.strip();
        info.setOrientation(LinearLayout.VERTICAL);
        info.setPadding(ui.dp(26),0,0,0);
        columns.addView(info,new LinearLayout.LayoutParams(0,-1,1));
        status = ui.line("正在准备安全连接…",17,MINT);
        status.setTypeface(MEDIUM);
        info.addView(status, -1, ui.dp(35));
        TextView detail = ui.text("手机与电视连接同一家庭网络。用浏览器扫码粘贴密钥，验证通过后在电视上选模型并保存。",15,WHITE);
        detail.setLineSpacing(ui.dp(3),1);
        info.addView(detail,-1,ui.dp(58));
        address = ui.line("",14,WHITE);
        info.addView(address,-1,ui.dp(26));
        TextView caution = ui.text("本机使用自签名证书。遇到警告，请先核对地址和证书 SHA-256 指纹。无法核对请改用遥控器。",13,SECONDARY);
        info.addView(caution,-1,ui.dp(51));
        identity = ui.text("",13,QUIET);
        identity.setTypeface(Typeface.MONOSPACE);
        info.addView(identity,-1,ui.dp(43));
        sheet.add(columns,228,15);
        boolean existing = !original.apiKey.isEmpty();
        TextView focus = sheet.actions("改用遥控器输入", manual, existing ? "清除凭证" : "取消", cancelOrClear);
        sheet.show(focus);
        sheet.dialog.setOnDismissListener(d -> close());
        worker.execute(this::open);
    }

    private void open() {
        PhoneServer local = null;
        try {
            original.requireCurrent();
            InetAddress ip = PhoneIdentity.address(ui.activity);
            PhoneIdentity tls = new PhoneIdentity();
            if (closed) return;
            PairingSession fresh = new PairingSession(SystemClock::elapsedRealtime);
            PhoneServer created = new PhoneServer(tls.context, ip, fresh, original.provider.label,
                    this::verify, () -> main.post(this::received));
            local = created;
            int side = ui.dp(212);
            BitMatrix matrix = new QRCodeWriter().encode(created.url(), BarcodeFormat.QR_CODE, side, side);
            Bitmap bitmap = Bitmap.createBitmap(side, side, Bitmap.Config.ARGB_8888);
            int[] pixels = new int[side * side];
            for (int y = 0; y < side; y++) for (int x = 0; x < side; x++)
                pixels[y * side + x] = matrix.get(x,y) ? INK : WHITE;
            bitmap.setPixels(pixels,0,side,0,0,side,side);
            main.post(() -> {
                if (closed || !sheet.dialog.isShowing()) { created.close(); return; }
                session = fresh;
                server = created;
                created.start();
                address.setText(created.url().split("#",2)[0]);
                identity.setText(tls.fingerprint.substring(0,32) + "\n" + tls.fingerprint.substring(32));
                qr.setImageBitmap(bitmap);
                tick();
            });
        } catch (Exception failure) {
            if (local != null) local.close();
            main.post(() -> {
                if (closed) return;
                status.setTextColor(ALERT);
                status.setText("无法开启扫码，请检查局域网或用遥控器");
                qr.setVisibility(android.view.View.GONE);
            });
        }
    }

    private void tick() {
        if (closed) return;
        long seconds = (session.left() + 999) / 1000;
        if (seconds <= 0 || session.exhausted()) {
            qr.setImageBitmap(null);
            status.setText("本次扫码已结束，请返回后重新打开");
            status.setTextColor(ALERT);
            close();
            return;
        }
        status.setText(original.provider.label + (directory == null ?
                String.format(Locale.ROOT, "    ·    %d:%02d 后失效", seconds/60,seconds%60) : "    ·    正在验证密钥…"));
        main.postDelayed(this::tick, 500);
    }

    private int verify(String key) {
        ModelDirectory request = new ModelDirectory();
        directory = request;
        try {
            if (closed) return 410;
            TranslationSettings next = original.withKey(key);
            List<ModelInfo> choices = request.discover(next);
            next.requireCurrent();
            if (closed) return 410;
            verified = next;
            models = choices;
            return 200;
        } catch (TranslationSettings.AccountChanged e) { return 410; }
        catch (ModelDirectory.CredentialsRejected e) { return 422; }
        catch (IOException | RuntimeException e) { return 503; }
        finally { directory = null; }
    }

    private void received() {
        if (closed || !sheet.dialog.isShowing() || session.left() == 0) return;
        sheet.dialog.dismiss();
        receive.ready(verified, models);
        verified = null;
        models = null;
    }

    void close() {
        if (stopped) return;
        stopped = true;
        closed = true;
        if (session != null) session.close();
        PhoneServer active = server;
        ModelDirectory pending = directory;
        if (active != null || pending != null) new Thread(() -> {
            if (pending != null) pending.cancel();
            if (active != null) active.close();
        }, "Verba-StopSetup").start();
    }

    void dismiss() {
        if (!closed) close();
        if (sheet.dialog.isShowing()) sheet.dialog.dismiss();
    }
}
