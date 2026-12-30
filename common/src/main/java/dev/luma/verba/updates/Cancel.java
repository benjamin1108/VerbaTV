package dev.luma.verba.updates;

import java.io.InterruptedIOException;
import java.util.HashSet;
import java.util.Set;

/** Crosses the UI, transfer executor and blocking HTTP calls. */
final class Cancel {
    private final Set<Runnable> hooks = new HashSet<>();
    private volatile boolean stopped;

    void check() throws InterruptedIOException {
        if (stopped || Thread.currentThread().isInterrupted()) throw new InterruptedIOException("已取消");
    }

    synchronized void add(Runnable hook) throws InterruptedIOException {
        check();
        hooks.add(hook);
    }

    synchronized void remove(Runnable hook) {
        hooks.remove(hook);
    }

    synchronized void pause(long millis) throws InterruptedIOException {
        check();
        try {
            if (millis > 0) wait(millis);
        } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
        }
        check();
    }

    void cancel() {
        Runnable[] batch;
        synchronized (this) {
            if (stopped) return;
            stopped = true;
            batch = hooks.toArray(new Runnable[0]);
            hooks.clear();
            notifyAll();
        }
        for (Runnable hook : batch) hook.run();
    }
}
