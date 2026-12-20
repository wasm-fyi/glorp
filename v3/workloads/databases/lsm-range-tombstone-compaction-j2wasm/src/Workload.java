public final class Workload {
    private static final int[] sequence = new int[1536];
    private static final int[] payload = new int[1536];
    private static final int[] keyDeletion = new int[1536];
    private static final int[] rangeStart = new int[97];
    private static final int[] rangeEnd = new int[97];
    private static final int[] rangeSequence = new int[97];
    private static final int[] active = new int[97];

    public static int benchmark() {
        int digest = 17;
        for (int store = 0; store < 59; store++) {
            for (int key = 0; key < 1536; key++) {
                sequence[key] = 0;
                payload[key] = 0;
                keyDeletion[key] = 0;
            }
            // Reduce point versions to the newest put and newest delete per key.
            for (int row = 0; row < 3590; row++) {
                int key = (row * 301 + row / 23 * 69 + store * 37) % 1536;
                int version = 1 + row * 3 + (row + store) % 3;
                if ((row + store * 7) % 11 == 0) {
                    keyDeletion[key] = version;
                } else {
                    sequence[key] = version;
                    payload[key] = (row * 97 + key * 43 + store * 71) % 65521;
                }
            }
            // Insert range tombstones in starting-key order for a sweep of the
            // compacted index. Only overlapping spans participate at each key.
            for (int row = 0; row < 97; row++) {
                int first = (row * 47 + row * row * 19 + store * 17) % 1536;
                int end = first + 1 + (row * 173 + store * 13) % 87;
                int version = 1 + (113 * row + 791 * store) % 10719;
                int slot = row;
                while (slot > 0 && rangeStart[slot - 1] > first) {
                    rangeStart[slot] = rangeStart[slot - 1];
                    rangeEnd[slot] = rangeEnd[slot - 1];
                    rangeSequence[slot] = rangeSequence[slot - 1];
                    slot--;
                }
                rangeStart[slot] = first;
                rangeEnd[slot] = end;
                rangeSequence[slot] = version;
            }
            int cursor = 0;
            int outstanding = 0;
            int remaining = 0;
            for (int key = 0; key < 1536; key++) {
                while (cursor < 97 && rangeStart[cursor] <= key) {
                    active[outstanding] = cursor;
                    cursor++;
                    outstanding++;
                }
                int threshold = keyDeletion[key];
                int keeping = 0;
                for (int item = 0; item < outstanding; item++) {
                    int span = active[item];
                    if (key < rangeEnd[span]) {
                        active[keeping] = span;
                        keeping++;
                        if (rangeSequence[span] > threshold) {
                            threshold = rangeSequence[span];
                        }
                    }
                }
                outstanding = keeping;
                if (sequence[key] > threshold) {
                    remaining++;
                    digest = (digest * 31 + key * 23 + payload[key] + sequence[key]) % 16777213;
                }
            }
            digest = (digest * 31 + remaining) % 16777213;
        }
        return digest;
    }
}
