public final class Workload {
    private static final int[] endpoints = new int[1920];


    private static int clip(int x0, int y0, int x1, int y1) {
        var dx = x1 - x0;
        var dy = y1 - y0;
        var lower_n = 0;
        var lower_d = 1;
        var upper_n = 1;
        var upper_d = 1;
        for (int edge = 0; edge < (4); edge++) {
            var direction = 0;
            var capacity = 0;
            if (edge == 0) {
                direction = -dx;
                capacity = x0;
            } else if (edge == 1) {
                direction = dx;
                capacity = 191 - x0;
            } else if (edge == 2) {
                direction = -dy;
                capacity = y0;
            } else {
                direction = dy;
                capacity = 127 - y0;
            }
            if (direction == 0) {
                if (capacity < 0) {
                    return 0;
                }
                continue;
            }
            if (direction < 0) {
                var divisor = -direction;
                var numerator = -capacity;
                if (numerator * lower_d > lower_n * divisor) {
                    lower_n = numerator;
                    lower_d = divisor;
                }
            } else if (capacity * upper_d < upper_n * direction) {
                upper_n = capacity;
                upper_d = direction;
            }
        }
        if (lower_n * upper_d > upper_n * lower_d) {
            return 0;
        }
        var ax = (x0 * lower_d + dx * lower_n) / lower_d;
        var ay = (y0 * lower_d + dy * lower_n) / lower_d;
        var bx = (x0 * upper_d + dx * upper_n) / upper_d;
        var by = (y0 * upper_d + dy * upper_n) / upper_d;
        return 1 + 13 * ax + 17 * ay + 23 * bx + 31 * by;
    }

    public static int benchmark() {
        var digest = 17;
        for (int view = 0; view < (63); view++) {
            for (int line = 0; line < (1920 / 4); line++) {
                var offset = line * 4;
                endpoints[offset] = (line * 61 + view * 17 + line / 37 * 11) % 339 - 76;
                endpoints[offset + 1] = (line * 19 + view * 31) % 281 - 70;
                endpoints[offset + 2] = (line * 23 + view * 47 + line / 17 * 3) % 340 - 75;
                endpoints[offset + 3] = (line * 53 + view * 11) % 278 - 67;
            }
            for (int line = 0; line < (1920 / 4); line++) {
                var offset = line * 4;
                var measured = clip(endpoints[offset], endpoints[offset + 1], endpoints[offset + 2], endpoints[offset + 3]);
                digest = (digest * 31 + measured + line % 11) % 16777213;
            }
        }
        return digest;
    }
}
