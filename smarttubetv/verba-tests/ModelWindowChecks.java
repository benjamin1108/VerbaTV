package dev.luma.youtubetv;

public final class ModelWindowChecks {
    public static void main(String[] args) {
        if (ModelWindow.first(8, 9, 5) != 4) throw new AssertionError("nine models must fill last five rows");
        for (int rows : new int[] {3, 4, 5, 7}) {
            for (int count = 0; count < 300; count++) {
                int previous = 0;
                for (int i = 0; i < Math.max(count, 1); i++) {
                    int start = ModelWindow.first(i, count, rows);
                    if (start < 0 || start > i || i >= start + rows) throw new AssertionError("focus off screen");
                    if (start + Math.min(rows, count) > count) throw new AssertionError("empty tail");
                    if (start < previous || start > previous + 1) throw new AssertionError("jumped more than one row");
                    previous = start;
                }
            }
        }
        System.out.println("Model catalog scroll, focus continuity and tail checks passed.");
    }
}
