package dev.luma.youtubetv;

import com.liskovsoft.googlecommon.service.oauth.YouTubeAccount;
import com.liskovsoft.mediaserviceinterfaces.SignInService;
import com.liskovsoft.mediaserviceinterfaces.oauth.Account;
import com.liskovsoft.sharedutils.prefs.GlobalPreferences;
import com.liskovsoft.youtubeapi.service.YouTubeServiceManager;

import java.io.IOException;
import java.util.List;

/** The selected YouTube identity is independent of SmartTube's optional per-account UI settings. */
final class TranslationAccount {
    private TranslationAccount() {}

    static TranslationSettings.Identity current() throws IOException {
        if (!GlobalPreferences.isInitialized()) throw new IOException("账号正在加载，请稍后再试。");
        SignInService service = YouTubeServiceManager.instance().getSignInService();
        Account account = service.getSelectedAccount();
        if (account == null) {
            List<Account> accounts = service.getAccounts();
            return TranslationSettings.Identity.guest(accounts != null && accounts.isEmpty());
        }
        YouTubeAccount youtube = account instanceof YouTubeAccount ? (YouTubeAccount) account : null;
        // Account.getId() may be zero for multiple channels. Never stringify an Account or read its OAuth token.
        return TranslationSettings.Identity.signed(account.getName(), account.getEmail(),
                youtube != null ? youtube.getPageIdToken() : null,
                youtube != null ? youtube.getChannelName() : null);
    }
}
