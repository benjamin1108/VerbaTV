package com.liskovsoft.smartyoutubetv2.common.app.models.errors;

import android.content.Context;
import com.liskovsoft.smartyoutubetv2.common.R;
import com.liskovsoft.smartyoutubetv2.common.app.presenters.SearchPresenter;
import com.liskovsoft.smartyoutubetv2.common.app.presenters.YTSignInPresenter;

public class SignInError implements ErrorFragmentData {
    private final Context mContext;

    private final boolean guestHome;

    public SignInError(Context context) {
        this(context, false);
    }

    public SignInError(Context context, boolean guestHome) {
        mContext = context;
        this.guestHome = guestHome;
    }

    public boolean isGuestHome() {
        return guestHome;
    }

    @Override
    public void onAction() {
        if (guestHome) SearchPresenter.instance(mContext).startSearch("");
        else YTSignInPresenter.instance(mContext).startOrSelectAccount();
    }

    @Override
    public String getMessage() {
        if (guestHome) return "可以直接搜索公开视频。登录后可查看订阅和推荐。";
        return mContext.getString(R.string.library_signin_to_show_more);
    }

    @Override
    public String getActionText() {
        if (guestHome) return "直接搜索";
        return mContext.getString(R.string.action_signin);
    }
}
