package dev.luma.youtubetv;

import com.liskovsoft.googlecommon.service.oauth.YouTubeAccount;
import com.liskovsoft.mediaserviceinterfaces.SignInService;
import com.liskovsoft.mediaserviceinterfaces.oauth.Account;
import com.liskovsoft.sharedutils.prefs.GlobalPreferences;
import com.liskovsoft.youtubeapi.service.YouTubeServiceManager;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.security.MessageDigest;
import java.security.NoSuchAlgorithmException;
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
        return TranslationSettings.Identity.signed(account.getName(), account.getEmail(),
                youtube != null ? youtube.getPageIdToken() : null,
                youtube != null ? youtube.getChannelName() : null,
                fallbackKey(account, youtube));
    }

    private static String fallbackKey(Account account, YouTubeAccount youtube) {
        if (youtube != null) {
            String datasync = youtube.getDatasyncIdToken();
            if (datasync != null && !datasync.trim().isEmpty()) {
                return "datasync:" + datasync.trim();
            }
            String token = youtube.getRefreshToken();
            if (token != null && !token.trim().isEmpty()) {
                return "session:" + sha256Hex(token.trim());
            }
        }
        return account.getId() != 0 ? "id:" + account.getId() : null;
    }

    private static String sha256Hex(String input) {
        try {
            byte[] digest = MessageDigest.getInstance("SHA-256").digest(input.getBytes(StandardCharsets.UTF_8));
            StringBuilder out = new StringBuilder(64);
            for (byte b : digest) {
                out.append(Character.forDigit((b >>> 4) & 15, 16));
                out.append(Character.forDigit(b & 15, 16));
            }
            return out.toString();
        } catch (NoSuchAlgorithmException impossible) {
            throw new AssertionError(impossible);
        }
    }
}
