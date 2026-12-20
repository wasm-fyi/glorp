public final class Workload {
    private static final int[] pixels = new int[8960];
    private static final int[] filtered = new int[8960];
    private static final int[] image = new int[8960];
    private static final int[] samples = new int[126];
    private static final int[] prefix = new int[126];
    private static final int[] suffix = new int[126];

    private static int select(int a, int b, int open) {
        if (open > 0) {
            return a > b ? a : b;
        }
        return a < b ? a : b;
    }

    public static int benchmark() {
        int digest = 17;
        for (int scene = 0; scene < 26; scene++) {
            for (int row = 0; row < 80; row++) {
                for (int x = 0; x < 112; x++) {
                    int gradient = (row * 7 + x * 3 + row / 17 * (x / 9) * 11) % 181;
                    int speck = (row * 43 + x * 61 + 17 * scene) % 53 < 7 ? 61 : 0;
                    pixels[row * 112 + x] = gradient + speck + (13 * scene + row + x) % 13;
                }
            }
            int radius = 2 + scene % 6;
            int width = 2 * radius + 1;
            for (int pass = 0; pass < 4; pass++) {
                int open = pass / 2;
                int horizontal = pass % 2 == 0 ? 1 : 0;
                int lines = horizontal == 1 ? 80 : 112;
                int length = horizontal == 1 ? 112 : 80;
                int stride = horizontal == 1 ? 1 : 112;
                int padded = length + 2 * radius;
                for (int line = 0; line < lines; line++) {
                    int start = horizontal == 1 ? line * 112 : line;
                    for (int i = 0; i < padded; i++) {
                        int position = i - radius;
                        if (position < 0) {
                            position = 0;
                        }
                        if (position >= length) {
                            position = length - 1;
                        }
                        int path = start + position * stride;
                        if (pass == 0) {
                            samples[i] = pixels[path];
                        } else if (horizontal == 1) {
                            samples[i] = image[path];
                        } else {
                            samples[i] = filtered[path];
                        }
                        prefix[i] = i % width == 0 ? samples[i] : select(prefix[i - 1], samples[i], open);
                    }
                    // Block suffix and prefix extrema cover each sliding window
                    // with two lookups, regardless of the selected radius.
                    for (int i = padded - 1; i >= 0; i--) {
                        suffix[i] = (i + 1) % width == 0 || i == padded - 1
                            ? samples[i] : select(suffix[i + 1], samples[i], open);
                    }
                    for (int i = 0; i < length; i++) {
                        int result = select(suffix[i], prefix[i + width - 1], open);
                        int path = start + i * stride;
                        if (horizontal == 1) {
                            filtered[path] = result;
                        } else {
                            image[path] = result;
                        }
                    }
                }
            }
            for (int p = 0; p < 8960; p++) {
                int spot = pixels[p] - image[p];
                digest = (31 * digest + 11 * spot + p % 31) % 16777213;
            }
        }
        return digest;
    }
}
