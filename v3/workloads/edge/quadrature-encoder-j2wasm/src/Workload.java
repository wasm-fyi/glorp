public final class Workload {
    private static final int[] readings = new int[1536];


    private static int gray(int index) {
        var value = index % 4;
        return ((value < 2) ? (value) : (5 - value));
    }

    private static int phase(int state) {
        return ((state < 2) ? (state) : (5 - state));
    }

    public static int benchmark() {
        var position = 4096;
        for (int tick = 0; tick < (1536); tick++) {
            if (tick % 93 < 49) {
                position++;
            } else {
                position--;
            }
            var observed = position;
            if (tick % 43 == 11) {
                observed -= 1;
            } else if (tick % 107 == 29) {
                observed += 1;
            }
            readings[tick] = gray(observed);
        }

        var previous = 0;
        var count = 4096;
        var invalid = 0;
        var digest = 17;
        for (int tick = 0; tick < (1536); tick++) {
            var next = phase(readings[tick]);
            var difference = (next - previous + 4) % 4;
            if (difference == 1) {
                count++;
            } else if (difference == 3) {
                count--;
            } else if (difference == 2) {
                invalid++;
            }
            if (tick % 13 == 0) {
                digest = (digest * 31 + count + invalid * 3) % 16777213;
            }
            previous = next;
        }
        return (digest * 31 + count + invalid * 7) % 16777213;
    }
}
