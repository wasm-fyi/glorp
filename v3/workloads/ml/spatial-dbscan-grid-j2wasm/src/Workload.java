public final class Workload {
    private static final int[] x = new int[384];
    private static final int[] y = new int[384];
    private static final int[] head = new int[64];
    private static final int[] next = new int[384];
    private static final int[] support = new int[384];
    private static final int[] group = new int[384];
    private static final int[] queue = new int[384];

    private static int near(int a, int b) {
        int dx = x[a] - x[b];
        int dy = y[a] - y[b];
        return dx * dx + dy * dy <= 49 ? 1 : 0;
    }

    public static int benchmark() {
        int digest = 17;
        for (int survey = 0; survey < 42; survey++) {
            for (int cell = 0; cell < 64; cell++) {
                head[cell] = -1;
            }
            for (int i = 0; i < 384; i++) {
                int cluster = i % 5;
                int cx = 12 + (13 * cluster + 17 * survey + cluster * survey) % 37;
                int cy = 12 + (19 * cluster + 23 * survey + survey / 7) % 37;
                if (i % 9 == 0) {
                    x[i] = (37 * i + 19 * survey + i / 13) % 64;
                    y[i] = (61 * i + 13 * survey) % 64;
                } else {
                    x[i] = cx + (i * 17 + survey * 29 + i / 19) % 17 - 8;
                    y[i] = cy + (i * 23 + survey * 61 + i / 7) % 17 - 8;
                }
                int bucket = 8 * (y[i] / 8) + x[i] / 8;
                next[i] = head[bucket];
                head[bucket] = i;
                group[i] = 0;
            }

            // Uniform bins bound each radius query to at most nine cells.
            for (int i = 0; i < 384; i++) {
                int count = 0;
                int row = y[i] / 8;
                int column = x[i] / 8;
                for (int by = row - 1; by <= row + 1; by++) {
                    for (int bx = column - 1; bx <= column + 1; bx++) {
                        if (by >= 0 && by < 8 && bx >= 0 && bx < 8) {
                            int point = head[8 * by + bx];
                            while (point >= 0) {
                                count += near(i, point);
                                point = next[point];
                            }
                        }
                    }
                }
                support[i] = count;
            }
            int clusterCount = 0;
            for (int i = 0; i < 384; i++) {
                if (group[i] == 0) {
                    if (support[i] < 5) {
                        group[i] = -1;
                    } else {
                        clusterCount++;
                        group[i] = clusterCount;
                        int start = 0;
                        int end = 1;
                        queue[0] = i;
                        while (start < end) {
                            int center = queue[start];
                            start++;
                            int row = y[center] / 8;
                            int column = x[center] / 8;
                            for (int by = row - 1; by <= row + 1; by++) {
                                for (int bx = column - 1; bx <= column + 1; bx++) {
                                    if (by >= 0 && by < 8 && bx >= 0 && bx < 8) {
                                        int point = head[8 * by + bx];
                                        while (point >= 0) {
                                            if (group[point] <= 0 && near(center, point) == 1) {
                                                int old = group[point];
                                                group[point] = clusterCount;
                                                if (old == 0 && support[point] >= 5) {
                                                    queue[end] = point;
                                                    end++;
                                                }
                                            }
                                            point = next[point];
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            for (int i = 0; i < 384; i++) {
                digest = (31 * digest + 17 * (group[i] + 1) + support[i]) % 16777213;
            }
            digest = (31 * digest + clusterCount) % 16777213;
        }
        return digest;
    }
}
