public final class Workload {
    private static final int[] bitmap = new int[12000];

    private static void write16(int pos, int value) {
        bitmap[pos] = value % 256;
        bitmap[pos + 1] = value / 256;
    }

    private static void write32(int pos, int value) {
        int low = value % 65536;
        if (low < 0) {
            low += 65536;
        }
        int high = (value - low) / 65536;
        if (high < 0) {
            high += 65536;
        }
        write16(pos, low);
        write16(pos + 2, high);
    }

    private static int read16(int pos) {
        return bitmap[pos] + 256 * bitmap[pos + 1];
    }

    private static int read32(int pos) {
        int high = read16(pos + 2);
        if (high > 32767) {
            high -= 65536;
        }
        return read16(pos) + 65536 * high;
    }

    private static void encode(int width, int height, int scene) {
        int stride = (width + 3) / 4 * 4;
        int offset = 310;
        write16(0, 19778);
        write32(2, offset + stride * height);
        write32(10, offset);
        write32(14, 40);
        write32(18, width);
        int signedRows = scene % 2 == 0 ? -height : height;
        write32(22, signedRows);
        write16(26, 1);
        write16(28, 8);
        write32(46, 64);
        for (int color = 0; color < 64; color++) {
            int entry = 54 + 4 * color;
            bitmap[entry] = (color * 23 + scene * 17) % 256;
            bitmap[entry + 1] = (color * 13 + scene * 11) % 256;
            bitmap[entry + 2] = (color * 19 + scene * 7) % 256;
        }
        for (int y = 0; y < height; y++) {
            int physical = signedRows < 0 ? y : height - 1 - y;
            int row = offset + stride * physical;
            for (int x = 0; x < width; x++) {
                bitmap[row + x] = (x / 7 * 13 + y / 5 * 19 + x * y + 5 * scene) % 64;
            }
        }
    }

    private static int scan(int seed) {
        if (read16(0) != 19778 || read16(28) != 8) {
            return -1;
        }
        int width = read32(18);
        int rows = read32(22);
        int index = read32(10);
        int base = 14 + read32(14);
        int stride = (width + 3) / 4 * 4;
        int height = rows < 0 ? -rows : rows;
        int digest = seed;
        for (int y = 0; y < height; y++) {
            int physical = rows < 0 ? y : height - 1 - y;
            int row = index + stride * physical;
            for (int x = 0; x < width; x++) {
                int color = base + 4 * bitmap[row + x];
                int light = (29 * bitmap[color] + 150 * bitmap[color + 1] + 77 * bitmap[color + 2] + 128) / 256;
                digest = (31 * digest + light + (x + 2 * y) % 37) % 16777213;
            }
        }
        return digest;
    }

    public static int benchmark() {
        int digest = 17;
        for (int scene = 0; scene < 47; scene++) {
            encode(29 + 17 * scene % 91, 37 + 11 * scene % 49, scene);
            digest = scan(digest);
        }
        return digest;
    }
}
