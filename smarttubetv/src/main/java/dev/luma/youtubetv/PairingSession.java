package dev.luma.youtubetv;

import java.io.Closeable;
import java.security.SecureRandom;

/** One capability per TV window. Expiry uses elapsed time even if network time changes. */
final class PairingSession implements Closeable {
    interface Clock { long now(); }
    interface Verify { int check(String key); }
    private final Clock clock;
    private final long deadline;
    final String token;
    private boolean closed, consumed, checking;
    private int attempts;

    PairingSession(Clock clock) {
        this.clock = clock;
        deadline = clock.now() + 180000L;
        byte[] random = new byte[24];
        new SecureRandom().nextBytes(random);
        token = hex(random);
    }

    static String hex(byte[] bytes) {
        StringBuilder out = new StringBuilder();
        for (byte b : bytes) out.append(Character.forDigit((b >> 4) & 15, 16)).append(Character.forDigit(b & 15, 16));
        return out.toString();
    }

    synchronized long left() { return closed ? 0 : Math.max(0, deadline - clock.now()); }
    synchronized boolean exhausted() { return attempts >= 6 && !checking && !consumed; }
    @Override public synchronized void close() { closed = true; }

    int submit(String ticket, String key, Verify verify) {
        synchronized (this) {
            if (left() == 0) return 410;
            if (!token.equals(ticket)) return 403;
            if (consumed || checking) return 409;
            if (attempts >= 6) return 429;
            if (key == null || !key.matches("[!-~]{1,4096}")) return 400;
            attempts++;
            checking = true;
        }
        int result;
        try { result = verify.check(key); }
        catch (RuntimeException ignored) { result = 503; }
        synchronized (this) {
            checking = false;
            if (left() == 0) return 410;
            if (result == 200) consumed = true;
            if (result == 410) closed = true;
            return result;
        }
    }
}
