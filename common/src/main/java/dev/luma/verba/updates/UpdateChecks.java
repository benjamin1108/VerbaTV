package dev.luma.verba.updates;

import java.io.IOException;
import java.io.InterruptedIOException;
import java.net.SocketTimeoutException;
import java.util.concurrent.ExecutionException;
import java.util.concurrent.FutureTask;
import java.util.concurrent.RejectedExecutionException;
import java.util.concurrent.SynchronousQueue;
import java.util.concurrent.ThreadPoolExecutor;
import java.util.concurrent.TimeUnit;
import java.util.concurrent.TimeoutException;

/** Shares an in-flight check. The budget includes every redirect and even non-interruptible DNS. */
final class UpdateChecks {
    interface Reader { String read(Cancel token) throws IOException; }
    private final Reader reader;
    private final int totalMs;
    private final ThreadPoolExecutor network = new ThreadPoolExecutor(0, 2, 20, TimeUnit.SECONDS,
            new SynchronousQueue<>(), r -> {
                Thread t = new Thread(r, "VerbaManifest");
                t.setDaemon(true);
                return t;
            });
    private Flight flight;

    private final class Flight {
        final Cancel token = new Cancel();
        final long deadline = System.nanoTime() + TimeUnit.MILLISECONDS.toNanos(totalMs);
        final FutureTask<String> job = new FutureTask<>(() -> reader.read(token));
        int users;
    }

    UpdateChecks(Reader reader, int totalMs) {
        this.reader = reader;
        this.totalMs = totalMs;
    }

    private synchronized Flight acquire() throws IOException {
        if (flight == null || flight.job.isDone() || flight.deadline - System.nanoTime() <= 0) {
            Flight next = new Flight();
            try {
                network.execute(next.job);
            } catch (RejectedExecutionException busy) {
                throw new IOException("检查更新暂时繁忙，请稍后重试");
            }
            flight = next;
        }
        flight.users++;
        return flight;
    }

    String read() throws IOException {
        Flight current = acquire();
        try {
            return current.job.get(current.deadline - System.nanoTime(), TimeUnit.NANOSECONDS);
        } catch (TimeoutException timeout) {
            throw new SocketTimeoutException("检查更新超时");
        } catch (InterruptedException cancelled) {
            Thread.currentThread().interrupt();
            throw new InterruptedIOException("已取消");
        } catch (ExecutionException failed) {
            Throwable cause = failed.getCause();
            if (cause instanceof IOException) throw (IOException) cause;
            throw new IOException("无法读取更新信息");
        } finally {
            boolean abort;
            synchronized (this) {
                abort = --current.users == 0 && !current.job.isDone();
                if (current == flight && current.users == 0) flight = null;
            }
            if (abort) {
                current.job.cancel(true);
                current.token.cancel();
            }
        }
    }
}
