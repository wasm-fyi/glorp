public final class Workload {
    private static final int[] terrain = new int[2912];
    private static final int[] cost = new int[2912];
    private static final int[] forward = new int[2912];
    private static final int[] backward = new int[2912];
    private static final int[] bucketHead = new int[8192];

    private static void unlink(int pixel, int rank) {
        int predecessor = backward[pixel];
        int successor = forward[pixel];
        if (predecessor >= 0) {
            forward[predecessor] = successor;
        } else {
            bucketHead[rank] = successor;
        }
        if (successor >= 0) {
            backward[successor] = predecessor;
        }
    }

    private static void enqueue(int pixel, int rank) {
        int next = bucketHead[rank];
        if (next >= 0) {
            backward[next] = pixel;
        }
        backward[pixel] = -1;
        forward[pixel] = next;
        bucketHead[rank] = pixel;
        cost[pixel] = rank;
    }

    private static void relax(int pixel, int basin, int label) {
        int barrier = terrain[pixel] > basin ? terrain[pixel] : basin;
        int trial = 16 * barrier + label;
        int previous = cost[pixel];
        if (trial < previous) {
            if (previous < 8192) {
                unlink(pixel, previous);
            }
            enqueue(pixel, trial);
        }
    }

    public static int benchmark() {
        int digest = 17;
        for (int scene = 0; scene < 28; scene++) {
            for (int bucket = 0; bucket < 8192; bucket++) {
                bucketHead[bucket] = -1;
            }
            for (int cell = 0; cell < 2912; cell++) {
                int y = cell / 56;
                int x = cell % 56;
                int dx = x - (17 + scene % 19);
                int dy = y - (19 + scene % 11);
                terrain[cell] = (dx * dx + dy * dy + x * y * 3 + x * 13 + y * 17) % 503;
                cost[cell] = 8192;
            }
            for (int label = 1; label <= 8; label++) {
                int seed = (label * 173 + scene * 37) % 2912;
                enqueue(seed, 16 * terrain[seed] + label);
            }
            for (int rank = 0; rank < 8192; rank++) {
                while (bucketHead[rank] >= 0) {
                    int cell = bucketHead[rank];
                    int x = cell % 56;
                    int y = cell / 56;
                    int basin = rank / 16;
                    int label = rank % 16;
                    unlink(cell, rank);
                    if (x != 0) {
                        relax(cell - 1, basin, label);
                    }
                    if (x < 55) {
                        relax(cell + 1, basin, label);
                    }
                    if (y != 0) {
                        relax(cell - 56, basin, label);
                    }
                    if (y < 51) {
                        relax(cell + 56, basin, label);
                    }
                }
            }
            int boundary = 0;
            for (int cell = 0; cell < 2912; cell++) {
                int label = cost[cell] % 16;
                if (cell % 56 < 55 && label != cost[cell + 1] % 16) {
                    boundary++;
                }
                if (cell / 56 < 51 && label != cost[cell + 56] % 16) {
                    boundary++;
                }
                digest = (digest * 31 + 71 * label + cost[cell] / 16) % 16777213;
            }
            digest = (31 * digest + boundary + scene) % 16777213;
        }
        return digest;
    }
}
