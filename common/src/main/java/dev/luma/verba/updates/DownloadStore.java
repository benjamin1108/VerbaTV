package dev.luma.verba.updates;

import java.io.File;
import java.io.IOException;
import java.io.RandomAccessFile;

/** A complete bit is written only after the corresponding bytes are on disk.
 * The final digest is mandatory even for a fully cached file. No URL is persisted. */
final class DownloadStore {
    final File part;
    final int blocks;
    private final File map;
    private final int first, stride, size;

    DownloadStore(File cache, ReleaseInfo release, int block) throws IOException {
        File dir = new File(cache, "verba-download");
        if (!dir.isDirectory() && !dir.mkdirs()) throw new UpdateError("无法创建更新目录，请检查存储空间");
        size = release.size;
        first = Math.min(size, Math.min(block, 512 * 1024));
        stride = block;
        blocks = 1 + (size - first + block - 1) / block;
        String key = release.code + "-" + release.version + "-" + release.asset + "-" + release.digest + "-" + block;
        part = new File(dir, key + ".apk");
        map = new File(dir, key + ".bits");
        File[] stale = dir.listFiles();
        if (stale != null) for (File f : stale) {
            if (!f.equals(part) && !f.equals(map) && f.isFile()) f.delete();
        }
    }

    int start(int index) { return index == 0 ? 0 : first + (index - 1) * stride; }
    int end(int index) { return Math.min(start(index + 1), size) - 1; }
    int bytes(int index) { return end(index) - start(index) + 1; }

    boolean[] load() throws IOException {
        boolean[] complete = new boolean[blocks];
        if (map.length() != blocks || part.length() != size) reset();
        long needed = size;
        try (RandomAccessFile file = new RandomAccessFile(map, "r")) {
            for (int i = 0; i < blocks; i++) {
                complete[i] = file.read() == 1;
                if (complete[i]) needed -= bytes(i);
            }
        }
        if (needed > 0 && part.getParentFile().getUsableSpace() < needed)
            throw new UpdateError("存储空间不足，请清理空间后重试");
        return complete;
    }

    void reset() throws IOException {
        try (RandomAccessFile file = new RandomAccessFile(map, "rw")) {
            file.setLength(0);
            file.write(new byte[blocks]);
        }
        try (RandomAccessFile file = new RandomAccessFile(part, "rw")) {
            file.setLength(0);
            file.setLength(size);
        }
    }

    synchronized void commit(int index) throws IOException {
        try (RandomAccessFile file = new RandomAccessFile(map, "rw")) {
            if (index < 0) {
                for (int i = 0; i < blocks; i++) file.write(1);
            } else {
                file.seek(index);
                file.write(1);
            }
        }
    }

    void clear() {
        map.delete();
        part.delete();
    }
}
