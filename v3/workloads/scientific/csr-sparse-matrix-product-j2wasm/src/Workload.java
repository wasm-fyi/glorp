public final class Workload {
    private static final int[] aOffset = new int[45];
    private static final int[] aColumn = new int[2508];
    private static final int[] aValue = new int[2508];
    private static final int[] bOffset = new int[58];
    private static final int[] bColumn = new int[2793];
    private static final int[] bValue = new int[2793];
    private static final int[] accum = new int[49];
    private static final int[] stamp = new int[49];

    public static int benchmark() {
        int digest = 17;
        for (int epoch = 0; epoch < 71; epoch++) {
            int filled = 0;
            for (int row = 0; row < 44; row++) {
                aOffset[row] = filled;
                for (int col = 0; col < 57; col++) {
                    int gate = (37 * row + 19 * col + 11 * epoch + row * col) % 53;
                    if (gate < 13) {
                        aColumn[filled] = col;
                        aValue[filled] = (31 * row + 61 * col + 17 * epoch) % 25 - 12;
                        filled++;
                    }
                }
            }
            aOffset[44] = filled;
            filled = 0;
            for (int row = 0; row < 57; row++) {
                bOffset[row] = filled;
                for (int col = 0; col < 49; col++) {
                    int gate = (61 * row + 11 * col + 17 * epoch + row * col) % 67;
                    if (gate < 15) {
                        bColumn[filled] = col;
                        bValue[filled] = (13 * row + 29 * col + 37 * epoch) % 31 - 15;
                        filled++;
                    }
                }
            }
            bOffset[57] = filled;
            for (int col = 0; col < 49; col++) {
                stamp[col] = -1;
            }
            for (int row = 0; row < 44; row++) {
                // Accumulate products of the nonzero left entries and the
                // corresponding right rows. A row stamp avoids clearing sums.
                for (int p = aOffset[row]; p < aOffset[row + 1]; p++) {
                    int inner = aColumn[p];
                    for (int q = bOffset[inner]; q < bOffset[inner + 1]; q++) {
                        int column = bColumn[q];
                        if (stamp[column] != row) {
                            stamp[column] = row;
                            accum[column] = 0;
                        }
                        accum[column] += aValue[p] * bValue[q];
                    }
                }
                int count = 0;
                for (int col = 0; col < 49; col++) {
                    if (stamp[col] == row && accum[col] != 0) {
                        count++;
                        digest = (31 * digest + 60001 + accum[col] + 31 * col) % 16777213;
                    }
                }
                digest = (31 * digest + count + 7 * row) % 16777213;
            }
        }
        return digest;
    }
}
