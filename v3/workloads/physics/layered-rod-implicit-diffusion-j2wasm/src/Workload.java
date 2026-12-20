public final class Workload {
    private static final int[] state = new int[640];
    private static final int[] conductance = new int[641];
    private static final int[] factor = new int[640];
    private static final int[] solution = new int[640];

    public static int benchmark() {
        int digest = 17;
        for (int experiment = 0; experiment < 34; experiment++) {
            for (int segment = 0; segment < 640; segment++) {
                state[segment] = 2000 + (37 * segment + 23 * experiment + segment / 11 * 53) % 331;
            }
            for (int interfaceIndex = 0; interfaceIndex <= 640; interfaceIndex++) {
                conductance[interfaceIndex] = 12 + (7 * interfaceIndex + 61 * experiment + interfaceIndex / 31 * 19) % 57;
            }
            // Pre-factor the fixed spatial operator; each time step changes only
            // the source and the two boundary temperatures.
            for (int x = 0; x < 640; x++) {
                int lower = conductance[x];
                int upper = conductance[x + 1];
                int denominator = 256 + lower + upper;
                if (x > 0) {
                    denominator -= lower * factor[x - 1] / 4096;
                }
                factor[x] = upper * 4096 / denominator;
            }
            for (int step = 0; step < 76; step++) {
                int inlet = 1997 + (17 * step + 71 * experiment) % 493;
                int outlet = 1884 + (11 * step + 19 * experiment) % 421;
                for (int x = 0; x < 640; x++) {
                    int lower = conductance[x];
                    int upper = conductance[x + 1];
                    int denominator = 256 + lower + upper;
                    int rhs = 256 * state[x];
                    if ((x + 29 * step + 31 * experiment) % 79 < 17) {
                        rhs += (x % 31 + 23) * (step % 11 + 4);
                    }
                    if (x == 0) {
                        rhs += lower * inlet;
                    } else {
                        denominator -= lower * factor[x - 1] / 4096;
                        rhs += lower * solution[x - 1];
                    }
                    if (x == 639) {
                        rhs += upper * outlet;
                    }
                    solution[x] = rhs / denominator;
                }
                int downstream = 0;
                for (int x = 639; x >= 0; x--) {
                    if (x != 639) {
                        downstream = solution[x] + (factor[x] * downstream) / 4096;
                    } else {
                        downstream = solution[x];
                    }
                    state[x] = downstream;
                }
                for (int x = 0; x < 640; x += 9) {
                    digest = (31 * digest + state[x] + 7 * x) % 16777213;
                }
            }
        }
        return digest;
    }
}
