package com.liskovsoft.smartyoutubetv2.tv.ui.signin;

import android.content.Intent;
import android.os.Bundle;
import android.view.WindowManager;
import com.liskovsoft.smartyoutubetv2.tv.ui.common.LeanbackActivity;

public class SignInActivity extends LeanbackActivity {
    @Override
    public void onCreate(Bundle savedInstanceState) {
        getWindow().addFlags(WindowManager.LayoutParams.FLAG_SECURE);
        super.onCreate(savedInstanceState);

        if (null == savedInstanceState) {
            getSupportFragmentManager().beginTransaction()
                    .replace(android.R.id.content, new SignInFragment()).commit();
        }
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        getSupportFragmentManager().beginTransaction()
                .replace(android.R.id.content, new SignInFragment())
                .commitAllowingStateLoss();
    }

    @Override
    public void finish() {
        super.finish();

        finishReally();
    }
}
