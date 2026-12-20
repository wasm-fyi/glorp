public final class Workload {
    private static final int[] text = new int[512];
    private static final int[] rows = new int[512];
    private static final int[] temporary = new int[512];
    private static final int[] classes = new int[512];
    private static final int[] nextClass = new int[512];
    private static final int[] counts = new int[512];
    private static final int[] column = new int[512];
    private static final int[] mapping = new int[512];

    private static void offsets(int size) {
        int previous = 0;
        for (int i = 0; i < size; i++) {
            int old = counts[i];
            counts[i] = previous;
            previous += old;
        }
    }

    private static int transform(int length) {
        for (int shift = 0; shift < length; shift++) {
            classes[shift] = text[shift];
        }
        int bound = 128;
        int width = 1;
        while (width < length) {
            for (int i = 0; i < bound; i++) {
                counts[i] = 0;
            }
            for (int i = 0; i < length; i++) {
                counts[classes[(i + width) % length]]++;
            }
            offsets(bound);
            for (int i = 0; i < length; i++) {
                int key = classes[(i + width) % length];
                temporary[counts[key]] = i;
                counts[key]++;
            }
            for (int i = 0; i < bound; i++) {
                counts[i] = 0;
            }
            for (int i = 0; i < length; i++) {
                counts[classes[temporary[i]]]++;
            }
            offsets(bound);
            for (int i = 0; i < length; i++) {
                int row = temporary[i];
                int key = classes[row];
                rows[counts[key]] = row;
                counts[key]++;
            }

            int group = 0;
            nextClass[rows[0]] = group;
            for (int i = 1; i < length; i++) {
                int a = rows[i - 1];
                int b = rows[i];
                if (classes[a] != classes[b] || classes[(a + width) % length] != classes[(b + width) % length]) {
                    group++;
                }
                nextClass[b] = group;
            }
            bound = group + 1;
            for (int i = 0; i < length; i++) {
                classes[i] = nextClass[i];
            }
            width *= 2;
        }
        int origin = -1;
        for (int row = 0; row < length; row++) {
            int shift = rows[row];
            column[row] = text[(shift + length - 1) % length];
            if (shift == 0) {
                origin = row;
            }
        }
        return origin;
    }

    private static boolean invert(int length, int origin) {
        for (int letter = 0; letter < 128; letter++) {
            counts[letter] = 0;
        }
        for (int i = 0; i < length; i++) {
            counts[column[i]]++;
        }
        offsets(128);
        for (int i = 0; i < length; i++) {
            int letter = column[i];
            mapping[i] = counts[letter];
            counts[letter]++;
        }
        int row = origin;
        for (int pos = length - 1; pos >= 0; pos--) {
            if (text[pos] != column[row]) {
                return false;
            }
            row = mapping[row];
        }
        return true;
    }

    public static int benchmark() {
        int digest = 17;
        for (int block = 0; block < 211; block++) {
            int size = 257 + (block * 137 + block / 7 * 71) % 255;
            for (int offset = 0; offset < size - 1; offset++) {
                int segment = offset / 31;
                text[offset] = 21 + (segment * 29 + block * 37 + (offset % 31) * (1 + segment % 5)) % 97;
            }
            text[size - 1] = 0;
            int origin = transform(size);
            if (origin < 0 || !invert(size, origin)) {
                return -1;
            }
            digest = modFold(digest, origin);
            for (int i = 0; i < size; i++) {
                digest = modFold(digest, column[i] + i % 17);
            }
        }
        return digest;
    }

    private static int modFold(int digest, int value) {
        return (31 * digest + value) % 16777213;
    }
}
