public final class Workload {
    private static final int[] drawing = new int[384];
    private static final int[] encoded = new int[480];
    private static final int[] digits = new int[5];

    private static int encode(int length) {
        int used = 0;
        for (int offset = 0; offset < length; offset++) {
            // Four input bytes form a big-endian word. Keep it in base 85 to
            // avoid a temporary unsigned 32-bit value on tagged runtimes.
            int available = length - offset;
            int count = available > 4 ? 4 : available;
            int nonzero = 0;
            for (int digit = 0; digit < 5; digit++) {
                digits[digit] = 0;
            }
            for (int octet = 0; octet < 4; octet++) {
                int carry = octet < count ? drawing[offset + octet] : 0;
                nonzero += carry;
                for (int digit = 4; digit >= 0; digit--) {
                    int amount = 256 * digits[digit] + carry;
                    digits[digit] = amount % 85;
                    carry = amount / 85;
                }
            }
            if (nonzero == 0 && count == 4) {
                encoded[used] = 122;
                used++;
            } else {
                for (int digit = 0; digit < count + 1; digit++) {
                    encoded[used] = 33 + digits[digit];
                    used++;
                }
            }
            offset += 3;
        }
        return used;
    }

    public static int benchmark() {
        int digest = 17;
        for (int page = 0; page < 253; page++) {
            int length = 39 + (71 * page + 29 * (page / 7)) % 319;
            for (int pos = 0; pos < length; pos++) {
                int word = pos / 4;
                int value = (word + 3 * page) % 11 < 2 ? 0 : (19 * pos + 11 * page + 31 * word) % 256;
                drawing[pos] = value;
            }
            int used = encode(length);
            for (int i = 0; i < used; i++) {
                digest = (31 * digest + encoded[i] + i % 17) % 16777213;
            }
            digest = (31 * digest + used) % 16777213;
        }
        return digest;
    }
}
