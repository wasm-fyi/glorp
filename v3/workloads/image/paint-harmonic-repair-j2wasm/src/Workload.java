public final class Workload {
    private static final int[] current = new int[1280];
    private static final int[] source = new int[1280];
    private static final int[] missing = new int[1280];


    public static int benchmark() {
        var digest = 17;
        for (int plate = 0; plate < (27); plate++) {
            for (int index = 0; index < (1280); index++) {
                var x = index % 40;
                var y = index / 40;
                var intensity = (x * 7 + y * 13 + x * y + plate * 11) % 256;
                var center_x = 10 + plate * 3 % 22;
                var center_y = 6 + plate * 5 % 20;
                var dx = x - center_x;
                var dy = y - center_y;
                var damaged = x > 0 && x < 39 && y > 0 && y < 31 && dx * dx * 2 + dy * dy < 40;
                missing[index] = ((damaged) ? (1) : (0));
                source[index] = ((damaged) ? (128) : (intensity));
                current[index] = source[index];
            }
            for (int iteration_0 = 0; iteration_0 < (28); iteration_0++) {
                for (int index = 41; index < (1239); index++) {
                    if (missing[index] == 1) {
                        current[index] = (source[index - 1] + source[index + 1] +
                            source[index - 40] + source[index + 40] + 2) / 4;
                    }
                }
                for (int index = 41; index < (1239); index++) {
                    if (missing[index] == 1) {
                        source[index] = current[index];
                    }
                }
            }
            for (int index = 0; index < (1280); index++) {
                if (missing[index] == 1) {
                    digest = (digest * 31 + index * 3 + current[index]) % 16777213;
                }
            }
        }
        return digest;
    }
}
