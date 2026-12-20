public final class Workload {
    private static final int[] wave = new int[2800];

    private static void eightBits(int pos, int a, int b, int c, int d) {
        wave[pos] = a;
        wave[pos + 1] = b;
        wave[pos + 2] = c;
        wave[pos + 3] = d;
    }

    private static boolean tagAt(int pos, int a, int b, int c, int d) {
        return wave[pos] == a && wave[pos + 1] == b && wave[pos + 2] == c && wave[pos + 3] == d;
    }

    private static void write16(int pos, int value) {
        int word = value < 0 ? value + 65536 : value;
        wave[pos] = word % 256;
        wave[pos + 1] = word / 256;
    }

    private static void write32(int pos, int value) {
        write16(pos, value % 65536);
        write16(pos + 2, value / 65536);
    }

    private static int read16(int pos) {
        return wave[pos] + 256 * wave[pos + 1];
    }

    private static int read32(int pos) {
        return read16(pos) + 65536 * read16(pos + 2);
    }

    private static int encode(int frames, int padding, int clip) {
        eightBits(0, 82, 73, 70, 70);
        eightBits(8, 87, 65, 86, 69);
        eightBits(12, 102, 109, 116, 32);
        write32(16, 16);
        write16(20, 1);
        write16(22, 2);
        write32(24, 48000);
        write32(28, 192000);
        write16(32, 4);
        write16(34, 16);
        eightBits(36, 74, 85, 78, 75);
        write32(40, padding);
        int start = 44 + padding + padding % 2;
        eightBits(start, 100, 97, 116, 97);
        write32(start + 4, frames * 4);
        for (int frame = 0; frame < frames; frame++) {
            int l = ((frame * 137 + clip * 91) % 17001 - 8500) * (1 + frame / 101 % 3);
            int r = ((frame * 77 + clip * 47) % 15001 - 7500) * (1 + frame / 157 % 4);
            int offset = start + 8 + 4 * frame;
            write16(offset, l);
            write16(offset + 2, r);
        }
        int end = start + 8 + frames * 4;
        write32(4, end - 8);
        return end;
    }

    private static int squareCross(int magnitude) {
        int low = magnitude % 256;
        return 512 * (magnitude / 256) * low + low * low;
    }

    private static int rmsFloor(int sumHigh, int sumLow, int count) {
        // Compare sample squares in base 32768. The comparisons remain exact
        // on runtimes whose boxed or immediate integers have different widths.
        int lo = 0;
        int hi = 32768;
        while (hi - lo > 1) {
            int level = (lo + hi) / 2;
            int upper = level / 256;
            int cross = squareCross(level);
            int lowProduct = (cross % 32768) * count;
            int highProduct = (2 * upper * upper + cross / 32768) * count + lowProduct / 32768;
            if (highProduct < sumHigh || (highProduct == sumHigh && lowProduct % 32768 <= sumLow)) {
                lo = level;
            } else {
                hi = level;
            }
        }
        return lo;
    }

    private static int meter(int size, int seed) {
        if (!tagAt(0, 82, 73, 70, 70) || !tagAt(8, 87, 65, 86, 69)) {
            return -1;
        }
        int channels = 0;
        int offset = 12;
        int digest = seed;
        while (offset + 8 <= size) {
            int chunk = offset;
            int length = read32(chunk + 4);
            if (length > size - offset - 8) {
                return -1;
            }
            offset += 8;
            if (tagAt(chunk, 102, 109, 116, 32)) {
                channels = read16(offset + 2);
                if (channels != 2 || read16(offset + 14) != 16) {
                    return -1;
                }
            } else if (tagAt(chunk, 100, 97, 116, 97) && channels == 2) {
                int sumLow = 0;
                int sumHigh = 0;
                int count = 0;
                int peak = 0;
                int bytes = length / 2;
                for (int i = 0; i < bytes; i++) {
                    int word = read16(offset + i * 2);
                    int magnitude = word > 32767 ? 65536 - word : word;
                    int upper = magnitude / 256;
                    int cross = squareCross(magnitude);
                    sumLow += cross % 32768;
                    sumHigh += 2 * upper * upper + cross / 32768 + sumLow / 32768;
                    sumLow %= 32768;
                    count++;
                    if (magnitude > peak) {
                        peak = magnitude;
                    }
                    if (count == 128 || i + 1 == bytes) {
                        int rms = rmsFloor(sumHigh, sumLow, count);
                        digest = (31 * digest + 7 * rms + peak + count) % 16777213;
                        sumHigh = 0;
                        sumLow = 0;
                        count = 0;
                        peak = 0;
                    }
                }
            }
            offset += length + length % 2;
        }
        return digest;
    }

    public static int benchmark() {
        int digest = 17;
        for (int clip = 0; clip < 69; clip++) {
            int size = encode(250 + 13 * clip % 401, 7 * clip % 21, clip);
            digest = meter(size, digest);
        }
        return digest;
    }
}
