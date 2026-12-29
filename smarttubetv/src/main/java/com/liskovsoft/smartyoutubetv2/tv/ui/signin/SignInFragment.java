package com.liskovsoft.smartyoutubetv2.tv.ui.signin;

import android.graphics.Bitmap;
import com.google.zxing.BarcodeFormat;
import com.google.zxing.WriterException;
import com.google.zxing.common.BitMatrix;
import com.google.zxing.qrcode.QRCodeWriter;
import android.os.Bundle;
import android.text.TextUtils;
import androidx.annotation.NonNull;
import androidx.annotation.Nullable;
import android.content.ComponentName;
import android.content.Intent;
import android.net.Uri;
import android.view.LayoutInflater;
import android.view.View;
import android.view.ViewGroup;
import android.widget.ImageView;
import android.widget.TextView;
import androidx.fragment.app.Fragment;
import com.liskovsoft.smartyoutubetv2.common.app.presenters.SignInPresenter;
import com.liskovsoft.smartyoutubetv2.common.app.views.SignInView;
import com.liskovsoft.smartyoutubetv2.common.utils.Utils;
import com.liskovsoft.smartyoutubetv2.tv.R;

public final class SignInFragment extends Fragment implements SignInView {
    private SignInPresenter presenter;

    @Override
    public View onCreateView(@NonNull LayoutInflater inflater, ViewGroup container, @Nullable Bundle state) {
        return inflater.inflate(R.layout.fragment_signin, container, false);
    }

    @Override
    public void onViewCreated(@NonNull View view, @Nullable Bundle state) {
        super.onViewCreated(view, state);
        presenter = SignInPresenter.instance(requireContext());
        presenter.setView(this);
        View dismiss = view.findViewById(R.id.signin_later);
        dismiss.setOnClickListener(v -> presenter.onActionClicked());
        dismiss.requestFocus();
        presenter.onViewInitialized();
    }

    @Override
    public void onDestroyView() {
        presenter.onViewDestroyed();
        super.onDestroyView();
    }

    @Override
    public void showCode(String code, String url) {
        showCode(code, url, null);
    }

    @Override
    public void showCode(String userCode, String signInUrl, String fullSignInUrl) {
        View root = getView();
        if (root == null) return;
        TextView title = root.findViewById(R.id.signin_title);
        TextView prompt = root.findViewById(R.id.signin_prompt);
        TextView url = root.findViewById(R.id.signin_address);
        TextView code = root.findViewById(R.id.signin_code);
        ImageView scan = root.findViewById(R.id.signin_scan);
        View browser = root.findViewById(R.id.signin_browser);
        View block = root.findViewById(R.id.signin_qr);
        browser.setVisibility(View.GONE);
        block.setVisibility(View.GONE);
        code.setText(null);
        url.setText(null);
        String link = TextUtils.isEmpty(fullSignInUrl) ? signInUrl : fullSignInUrl;
        if (TextUtils.isEmpty(link) || TextUtils.isEmpty(userCode)) {
            title.setText("暂时无法登录");
            prompt.setText("请检查网络，返回后重试。");
            return;
        }

        boolean instant = link.startsWith("https://youtube.com/qr/activate/");
        title.setText(instant ? "登录 YouTube" : "登录 Google 账号");
        prompt.setText(instant ? "用手机扫描右侧二维码，选择账号并确认。\n登录完成后，电视会自动返回。"
                : "用手机扫描右侧二维码并输入下方代码。\n确认授权后，电视会自动返回。");
        url.setText(TextUtils.isEmpty(signInUrl) ? "登录代码" : "也可访问  " + signInUrl + "  输入代码");
        code.setText(userCode);
        Intent web = new Intent(Intent.ACTION_VIEW, Uri.parse("https://accounts.google.com/"));
        ComponentName target = web.resolveActivity(requireContext().getPackageManager());
        if (target != null && !target.getClassName().contains("BrowserStub")) {
            browser.setVisibility(View.VISIBLE);
            browser.setOnClickListener(v -> Utils.openLinkExt(requireContext(), link));
        }

        // The URL includes a short-lived authorization code. Never give it to an image service.
        try {
            BitMatrix qr = new QRCodeWriter().encode(link, BarcodeFormat.QR_CODE, 480, 480);
            Bitmap image = Bitmap.createBitmap(qr.getWidth(), qr.getHeight(), Bitmap.Config.RGB_565);
            int[] row = new int[qr.getWidth()];
            for (int y = 0; y < qr.getHeight(); y++) {
                for (int x = 0; x < row.length; x++) row[x] = qr.get(x, y) ? 0xFF000000 : 0xFFFFFFFF;
                image.setPixels(row, 0, row.length, 0, y, row.length, 1);
            }
            scan.setImageBitmap(image);
            block.setVisibility(View.VISIBLE);
        } catch (WriterException | IllegalArgumentException ignored) {
            prompt.setText("请在手机浏览器中打开下方网址，输入代码并确认授权。");
        }
    }

    @Override
    public void close() {
        if (getActivity() != null) getActivity().finish();
    }
}
