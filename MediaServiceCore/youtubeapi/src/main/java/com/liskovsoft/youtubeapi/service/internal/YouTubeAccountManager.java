package com.liskovsoft.youtubeapi.service.internal;

import androidx.annotation.NonNull;
import androidx.annotation.Nullable;

import com.liskovsoft.googlecommon.common.models.auth.AccessToken;
import com.liskovsoft.mediaserviceinterfaces.SignInService.OnAccountChange;
import com.liskovsoft.mediaserviceinterfaces.oauth.Account;
import com.liskovsoft.sharedutils.helpers.Helpers;
import com.liskovsoft.sharedutils.misc.WeakHashSet;
import com.liskovsoft.sharedutils.mylogger.Log;
import com.liskovsoft.sharedutils.prefs.GlobalPreferences;
import com.liskovsoft.youtubeapi.app.AppService;
import com.liskovsoft.youtubeapi.auth.V2.AuthService;
import com.liskovsoft.googlecommon.common.models.auth.UserCode;
import com.liskovsoft.googlecommon.common.models.auth.info.AccountInt;
import com.liskovsoft.sharedutils.rx.RxHelper;
import com.liskovsoft.youtubeapi.service.YouTubeSignInService;
import com.liskovsoft.googlecommon.service.oauth.YouTubeAccount;

import io.reactivex.Observable;

import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;

public class YouTubeAccountManager {
    private static final String TAG = YouTubeAccountManager.class.getSimpleName();
    private static YouTubeAccountManager sInstance;
    private volatile boolean mInitialized;
    private volatile boolean mInSignIn;
    private boolean mStorageSynced;
    private final YouTubeSignInService mSignInService;
    private final WeakHashSet<OnAccountChange> mListeners = new WeakHashSet<>();
    /**
     * Fix ConcurrentModificationException when using {@link #getSelectedAccount()}
     */
    private final List<Account> mAccounts = new CopyOnWriteArrayList<Account>() {
        @Override
        public boolean add(Account account) {
            if (account == null) {
                return false;
            }

            mergeAndRemove(account);

            return super.add(account);
        }

        private void mergeAndRemove(Account account) {
            int index = indexOf(account);

            if (index != -1) {
                Account matched = get(index);

                // Don't remove these lines or you won't be able to enter to the account.
                while (contains(account)) {
                    remove(account);
                }

                // Do merge after the remove not before!!!
                ((YouTubeAccount) account).merge(matched);
            }
        }
    };

    private YouTubeAccountManager(YouTubeSignInService signInService) {
        mSignInService = signInService;
    }

    public static YouTubeAccountManager instance(YouTubeSignInService signInService) {
        if (sInstance == null) {
            sInstance = new YouTubeAccountManager(signInService);
        }

        return sInstance;
    }

    public Observable<String> signInObserve() {
        return RxHelper.createLong(emitter -> {
            UserCode userCodeResult = getAuthService().getUserCode();

            if (userCodeResult == null) {
                RxHelper.onError(emitter, "User code result is empty");
                return;
            }

            emitter.onNext(userCodeResult.getUserCode());

            try {
                AccessToken token = getAuthService().getAccessTokenWait(userCodeResult.getDeviceCode());

                persistRefreshToken(token.getRefreshToken());

                emitter.onComplete();
            } catch (InterruptedException e) {
                // NOP
            }
        });
    }

    @Nullable
    public List<Account> getAccounts() {
        ensureInitialized();
        return mAccounts;
    }

    /**
     * Set selected account token
     */
    private void persistRefreshToken(String refreshToken) {
        if (refreshToken == null) {
            Log.e(TAG, "Refresh token is null");
            return;
        }

        ensureInitialized();
        mInSignIn = true;
        try {
            // Create initial account (with only refresh key)
            YouTubeAccount tempAccount = YouTubeAccount.fromToken(refreshToken);
            addAccount(tempAccount);

            // Use initial account to create auth header and fetch the accounts below
            mSignInService.invalidateCache();
            mSignInService.checkAuth();

            List<AccountInt> accountsInt = getAuthService().getAccounts(); // runs under auth header from above

            if (accountsInt != null && !accountsInt.isEmpty()) {
                // Remove initial account only after real account metadata has been fetched
                mAccounts.remove(tempAccount);

                YouTubeAccount firstNewAccount = null;
                boolean anyNewSelected = false;
                for (AccountInt accountInt : accountsInt) {
                    YouTubeAccount account = YouTubeAccount.from(accountInt);
                    account.setRefreshToken(refreshToken);
                    if (firstNewAccount == null) {
                        firstNewAccount = account;
                    }
                    if (account.isSelected()) {
                        anyNewSelected = true;
                    }
                    addAccount(account);
                }

                if (!anyNewSelected && firstNewAccount != null) {
                    for (Account account : mAccounts) {
                        ((YouTubeAccount) account).setSelected(firstNewAccount.equals(account));
                    }
                }
                mStorageSynced = true;
            } else {
                Log.e(TAG, "Accounts list is empty; keeping refresh token session with fallback profile");
                tempAccount.setName("YouTube");
                tempAccount.setSelected(true);
                mStorageSynced = false;
            }

            fixSelectedAccount();

            // Invalidate tempAccount auth cache so X-Goog-Pageid and final account headers are applied
            mSignInService.invalidateCache();
            mSignInService.checkAuth();

            persistAccounts();
            onAccountChanged();
        } finally {
            mInSignIn = false;
        }
    }

    private void addAccount(Account newAccount) {
        if (newAccount.isSelected()) {
            for (Account account : mAccounts) {
                ((YouTubeAccount) account).setSelected(false);
            }
        }

        mAccounts.add(newAccount);
    }

    public void selectAccount(Account newAccount) {
        if (Helpers.equals(newAccount, getSelectedAccount())) {
            return;
        }

        for (Account account : mAccounts) {
            ((YouTubeAccount) account).setSelected(newAccount != null && newAccount.equals(account));
        }

        persistAccounts();

        onAccountChanged();
    }

    public void removeAccount(Account account) {
        if (account != null && mAccounts.contains(account)) {
            mAccounts.remove(account);
            persistAccounts();

            onAccountChanged();
        }
    }

    public Account getSelectedAccount() {
        ensureInitialized();
        for (Account account : mAccounts) {
            if (account != null && account.isSelected()) {
                return account;
            }
        }

        return null;
    }

    private void persistAccounts() {
        setAccountManagerData(Helpers.mergeArray(mAccounts.toArray()));
    }

    private void restoreAccounts() {
        String data = getAccountManagerData();

        if (data != null) {
            String[] split = Helpers.splitArray(data);
            mAccounts.clear();

            for (String spec : split) {
                mAccounts.add(YouTubeAccount.from(spec));
            }
        }

        //notifyListeners();
    }

    private void setAccountManagerData(String data) {
        // We don't have context, so can't create instance here.
        // Let's hope someone already created one for us.
        if (GlobalPreferences.sInstance == null) {
            Log.e(TAG, "GlobalPreferences is null!");
            return;
        }

        GlobalPreferences.sInstance.setMediaServiceAccountData(data);
    }

    private String getAccountManagerData() {
        // We don't have context, so can't create instance here.
        // Let's hope someone already created one for us.
        if (GlobalPreferences.sInstance == null) {
            Log.e(TAG, "GlobalPreferences is null!");
            return null;
        }

        return GlobalPreferences.sInstance.getMediaServiceAccountData();
    }

    private void ensureInitialized() {
        if (!mInitialized && GlobalPreferences.sInstance != null) {
            init();
        }
    }

    public synchronized void init() {
        if (mInitialized || GlobalPreferences.sInstance == null) {
            return;
        }
        restoreAccounts();
        mInitialized = true;
        if (!mAccounts.isEmpty()) {
            notifyListeners();
        }
    }

    public void addOnAccountChange(OnAccountChange listener) {
        if (!mListeners.contains(listener)) {
            if (listener instanceof MediaServicePrefs) {
                mListeners.add(0, listener);
            } else {
                mListeners.add(listener);
            }
        }
    }

    /**
     * Fix situations when there is no selected account<br/>
     * Mark first one as selected.
     */
    private void fixSelectedAccount() {
        if (mAccounts.isEmpty()) {
            return;
        }

        if (getSelectedAccount() == null) {
            selectAccount(mAccounts.get(0));
        }
    }

    private void onAccountChanged() {
        mSignInService.invalidateCache();
        AppService.instance().invalidateCache(); // regenerate visitor data
        FormatInfoWrapper.resetClient();

        notifyListeners();
    }

    /**
     * Sync avatars, names and emails
     */
    public void syncStorage() {
        if (mStorageSynced || mInSignIn)
            return;

        List<Account> storedAccounts = getAccounts();

        if (storedAccounts != null && !storedAccounts.isEmpty()) {
            List<AccountInt> newAccounts = getAuthService().getAccounts();

            Account selectedAccount = getSelectedAccount();

            if (newAccounts != null && !newAccounts.isEmpty()) {
                String fallbackToken = selectedAccount instanceof YouTubeAccount
                        ? ((YouTubeAccount) selectedAccount).getRefreshToken() : null;
                boolean placeholderSelected = selectedAccount instanceof YouTubeAccount
                        && "YouTube".equals(selectedAccount.getName())
                        && selectedAccount.getEmail() == null
                        && ((YouTubeAccount) selectedAccount).getChannelName() == null;
                if (placeholderSelected) {
                    mAccounts.remove(selectedAccount);
                }
                YouTubeAccount firstSynced = null;
                boolean anySelected = false;
                for (AccountInt newAccount : newAccounts) {
                    YouTubeAccount account = YouTubeAccount.from(newAccount);
                    if (placeholderSelected && fallbackToken != null) {
                        account.setRefreshToken(fallbackToken);
                        account.setSelected(newAccount.isSelected());
                    } else {
                        account.setSelected(account.equals(selectedAccount));
                    }
                    if (firstSynced == null) {
                        firstSynced = account;
                    }
                    if (account.isSelected()) {
                        anySelected = true;
                    }
                    addAccount(account);
                }
                if (placeholderSelected && !anySelected && firstSynced != null) {
                    firstSynced.setSelected(true);
                }
                fixSelectedAccount();
                persistAccounts();
                if (placeholderSelected) {
                    onAccountChanged();
                }
                mStorageSynced = true;
            }
        } else {
            mStorageSynced = true;
        }
    }

    private void notifyListeners() {
        Account account = getSelectedAccount();

        // Fix sign in bug
        mListeners.forEach(listener -> {
            if (listener instanceof MediaServicePrefs) {
                listener.onAccountChanged(account);
            } else {
                RxHelper.runUser(() -> listener.onAccountChanged(account));
            }
        });
    }

    @NonNull
    private static AuthService getAuthService() {
        return AuthService.instance();
    }
}
