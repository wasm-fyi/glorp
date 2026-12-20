public final class Workload {
    private static final int[] left = new int[1688];
    private static final int[] right = new int[1688];
    private static final int[] maximum = new int[1688];
    private static final int[] queue = new int[1688];
    private static final int[] gains = new int[1664];

    private static int magnitude(int value) {
        return value < 0 ? -value : value;
    }

    public static int benchmark() {
        int digest = 17;
        for (int take = 0; take < 31; take++) {
            for (int i = 0; i < 1688; i++) {
                int mid = 29 * ((17 * i + 61 * (i / 43) + take * 31) % 1103 - 551);
                int side = 23 * ((7 * i + take * 19) % 419 - 209);
                int transientValue = (i + 17 * take) % 97 < 3 ? 9130 : 0;
                left[i] = mid + side + transientValue;
                right[i] = mid - side + transientValue / 2;
                maximum[i] = magnitude(left[i]) > magnitude(right[i]) ? magnitude(left[i]) : magnitude(right[i]);
            }

            // A monotone deque exposes the peak in each 24-sample lookahead
            // span. Attack immediately and release gradually from attenuation.
            int head = 0;
            int tail = 0;
            int gain = 4096;
            for (int i = 0; i < 1687; i++) {
                while (tail > head && maximum[queue[tail - 1]] <= maximum[i]) {
                    tail--;
                }
                queue[tail] = i;
                tail++;
                if (queue[head] < i - 23) {
                    head++;
                }
                if (i >= 23) {
                    int peak = maximum[queue[head]];
                    int desired = peak > 15800 ? 64716800 / peak : 4096;
                    if (desired < gain) {
                        gain = desired;
                    } else {
                        gain += (desired - gain + 21) / 22;
                    }
                    gains[i - 23] = gain;
                }
            }
            for (int i = 0; i < 1664; i++) {
                int l = left[i] * gains[i] / 4096;
                int r = right[i] * gains[i] / 4096;
                digest = (31 * digest + l + 3 * r + gains[i] + 64000) % 16777213;
            }
        }
        return digest;
    }
}
