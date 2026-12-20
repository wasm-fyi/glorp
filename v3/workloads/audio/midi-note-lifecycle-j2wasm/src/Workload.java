public final class Workload {
    private static final int[] midi = new int[1792];
    private static final int[] begin = new int[128];

    private static int encode(int track) {
        midi[0] = 77;
        midi[1] = 84;
        midi[2] = 104;
        midi[3] = 100;
        midi[4] = 0;
        midi[5] = 0;
        midi[6] = 0;
        midi[7] = 6;
        midi[8] = 0;
        midi[9] = 0;
        midi[10] = 0;
        midi[11] = 1;
        midi[12] = 1;
        midi[13] = 224;
        midi[14] = 77;
        midi[15] = 84;
        midi[16] = 114;
        midi[17] = 107;
        int offset = 22;
        int running = 0;
        for (int note = 0; note < 312; note++) {
            int ticks = 1 + (41 * note + 27 * track + 13 * (note / 17)) % 183;
            if (ticks >= 128) {
                midi[offset] = 128 + ticks / 128;
                offset++;
            }
            midi[offset] = ticks % 128;
            offset++;
            int status = (note + note / 13 + track) % 9 < 6 ? 144 : 128;
            if (status != running) {
                midi[offset] = status;
                offset++;
                running = status;
            }
            midi[offset] = 36 + (13 * note + note / 7 * 7 + 19 * track) % 51;
            midi[offset + 1] = status == 144 ? 1 + (17 * note + 7 * track) % 120 : 0;
            offset += 2;
        }
        midi[offset] = 0;
        midi[offset + 1] = 255;
        midi[offset + 2] = 47;
        midi[offset + 3] = 0;
        offset += 4;
        midi[18] = 0;
        midi[19] = 0;
        midi[20] = (offset - 22) / 256;
        midi[21] = (offset - 22) % 256;
        return offset;
    }

    private static int measure(int length, int seed) {
        if (midi[0] != 77 || midi[1] != 84 || midi[2] != 104 || midi[3] != 100) {
            return -1;
        }
        if (midi[20] * 256 + midi[21] != length - 22) {
            return -1;
        }
        for (int key = 0; key < 128; key++) {
            begin[key] = -1;
        }
        int offset = 22;
        int clock = 0;
        int current = 0;
        int peak = 0;
        int status = 0;
        int digest = seed;
        while (offset < length) {
            int delta = 0;
            while (offset < length && midi[offset] >= 128) {
                delta = delta * 128 + midi[offset] % 128;
                offset++;
            }
            delta = delta * 128 + midi[offset] % 128;
            offset++;
            clock += delta;
            if (midi[offset] == 255) {
                break;
            }
            if (midi[offset] >= 128) {
                status = midi[offset];
                offset++;
            }
            int key = midi[offset];
            int velocity = midi[offset + 1];
            offset += 2;
            if (begin[key] >= 0) {
                digest = (31 * digest + 3 * (clock - begin[key]) + key) % 16777213;
                begin[key] = -1;
                current--;
            }
            if (status == 144 && velocity > 0) {
                begin[key] = clock;
                current++;
                if (current > peak) {
                    peak = current;
                }
            }
        }
        for (int key = 0; key < 128; key++) {
            if (begin[key] >= 0) {
                digest = (31 * digest + 3 * (clock - begin[key]) + key) % 16777213;
            }
        }
        return (31 * digest + 11 * peak + length + clock) % 16777213;
    }

    public static int benchmark() {
        int digest = 17;
        for (int track = 0; track < 95; track++) {
            digest = measure(encode(track), digest);
        }
        return digest;
    }
}
