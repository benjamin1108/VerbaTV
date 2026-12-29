package dev.luma.youtubetv;

/** Resolve a selection in a filtered model catalog to the first visible row. */
final class ModelWindow {
    private ModelWindow() {}

    static int first(int index, int count, int rows) {
        // Follow focus one row at a time. Keep both ends pinned even for partial pages.
        return Math.max(0, Math.min(index - rows / 2, count - rows));
    }
}
