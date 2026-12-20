public final class Workload {
    private static final int[] original = new int[3072];
    private static final int[] pixels = new int[3072];
    private static final int[] even = new int[32];
    private static final int[] odd = new int[32];

    private static int floorDivision(int a, int b) {
        return a >= 0 ? a / b : (a - b + 1) / b;
    }

    private static void forward(int base, int stride, int size) {
        int half = size / 2;
        for (int i = 0; i < half; i++) {
            even[i] = pixels[base + 2 * i * stride];
            odd[i] = pixels[base + (2 * i + 1) * stride];
        }
        for (int i = 0; i < half; i++) {
            int right = i < half - 1 ? even[i + 1] : even[i];
            odd[i] -= floorDivision(even[i] + right, 2);
        }
        for (int i = 0; i < half; i++) {
            int left = i > 0 ? odd[i - 1] : odd[i];
            pixels[base + i * stride] = even[i] + floorDivision(left + odd[i] + 2, 4);
            pixels[base + (i + half) * stride] = odd[i];
        }
    }

    private static void inverse(int base, int stride, int size) {
        int half = size / 2;
        for (int i = 0; i < half; i++) {
            odd[i] = pixels[base + (i + half) * stride];
        }
        for (int i = 0; i < half; i++) {
            int left = i > 0 ? odd[i - 1] : odd[i];
            even[i] = pixels[base + i * stride] - floorDivision(left + odd[i] + 2, 4);
        }
        for (int i = 0; i < half; i++) {
            int right = i < half - 1 ? even[i + 1] : even[i];
            pixels[base + 2 * i * stride] = even[i];
            pixels[base + (2 * i + 1) * stride] = odd[i] + floorDivision(even[i] + right, 2);
        }
    }

    public static int benchmark() {
        int digest = 17;
        for (int capture = 0; capture < 37; capture++) {
            for (int row = 0; row < 48; row++) {
                for (int col = 0; col < 64; col++) {
                    int signal = (13 * (row / 6) + 11 * (col / 13) + row * col / 19 + 17 * capture) % 211;
                    int noise = (31 * row + 53 * col + 97 * capture) % 33 - 16;
                    int pixel = row * 64 + col;
                    original[pixel] = signal + noise;
                    pixels[pixel] = original[pixel];
                }
            }
            for (int scale = 1; scale < 3; scale++) {
                int width = 64 / scale;
                int height = 48 / scale;
                for (int row = 0; row < height; row++) {
                    forward(row * 64, 1, width);
                }
                for (int col = 0; col < width; col++) {
                    forward(col, 64, height);
                }
            }

            // Soft-threshold detail subbands and preserve the approximation.
            int threshold = 5 + capture % 11;
            for (int row = 0; row < 48; row++) {
                for (int col = 0; col < 64; col++) {
                    if (row >= 12 || col >= 16) {
                        int offset = row * 64 + col;
                        int coefficient = pixels[offset];
                        if (coefficient >= threshold) {
                            pixels[offset] = coefficient - threshold;
                        } else if (coefficient <= -threshold) {
                            pixels[offset] = coefficient + threshold;
                        } else {
                            pixels[offset] = 0;
                        }
                    }
                }
            }
            for (int scale = 2; scale > 0; scale--) {
                int width = 64 / scale;
                int height = 48 / scale;
                for (int col = 0; col < width; col++) {
                    inverse(col, 64, height);
                }
                for (int row = 0; row < height; row++) {
                    inverse(row * 64, 1, width);
                }
            }
            for (int pixel = 0; pixel < 3072; pixel++) {
                int delta = pixels[pixel] - original[pixel];
                int error = delta < 0 ? -delta : delta;
                digest = (31 * digest + 256 + pixels[pixel] + 7 * error) % 16777213;
            }
        }
        return digest;
    }
}
