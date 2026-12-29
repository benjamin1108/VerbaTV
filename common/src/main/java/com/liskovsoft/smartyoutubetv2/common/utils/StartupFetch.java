package com.liskovsoft.smartyoutubetv2.common.utils;

import io.reactivex.Observable;
import io.reactivex.disposables.Disposable;
import io.reactivex.observables.ConnectableObservable;

/**
 * Hand off a single in-flight request from navigation to the screen that displays it.
 * Main-thread owned. The subscriber takes ownership of the connection on handoff.
 * There is no reusable feed or media cache across logins, retries or child profiles.
 */
public final class StartupFetch<T> {
    private final Runnable timeout = this::cancel;
    private ConnectableObservable<T> pending;
    private Disposable connection;
    private Object owner;
    private String key;
    private boolean child;

    public void start(String key, Object owner, boolean child, Observable<T> source) {
        cancel();
        if (source == null || key == null) return;
        this.key = key;
        this.owner = owner;
        this.child = child;
        pending = source.replay();
        connection = pending.connect();
        Utils.postDelayed(timeout, 8000);
    }

    public Observable<T> take(String key, Object owner, boolean child) {
        if (pending == null) return null;
        if (!this.key.equals(key) || owner != this.owner || child != this.child) {
            cancel();
            return null;
        }
        Disposable active = connection;
        Observable<T> result = pending.doFinally(active::dispose);
        clear();
        return result;
    }

    public void cancel() {
        if (connection != null) connection.dispose();
        clear();
    }

    private void clear() {
        Utils.removeCallbacks(timeout);
        pending = null;
        owner = key = null;
        connection = null;
    }
}
