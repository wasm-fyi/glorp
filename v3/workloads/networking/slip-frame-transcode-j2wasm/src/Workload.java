public final class Workload {
    private static final int[] frame = new int[600];
    private static final int[] encoded = new int[1204];


    private static int write_frame(int length) {
        var destination = 0;
        encoded[destination] = 192;
        destination++;
        for (int i = 0; i < (length); i++) {
            var value = frame[i];
            if (value == 192 || value == 219) {
                encoded[destination] = 219;
                destination++;
                encoded[destination] = ((value == 192) ? (220) : (221));
            } else {
                encoded[destination] = value;
            }
            destination++;
        }
        encoded[destination] = 192;
        return destination + 1;
    }

    private static int decode_frame(int size, int digest_before) {
        var cursor = 1;
        var decoded = 0;
        var digest = digest_before;
        while (cursor < size - 1) {
            var value = encoded[cursor];
            cursor++;
            if (value == 219) {
                var marker = encoded[cursor];
                cursor++;
                if (marker == 220) {
                    value = 192;
                } else if (marker == 221) {
                    value = 219;
                } else {
                    return -1;
                }
            }
            if (frame[decoded] != value) {
                return -1;
            }
            digest = (digest * 31 + value + decoded % 29) % 16777213;
            decoded++;
        }
        return (digest * 31 + size * 11 + decoded) % 16777213;
    }

    public static int benchmark() {
        var digest = 17;
        for (int packet = 0; packet < (321); packet++) {
            var length = 19 + (packet * 41 + packet / 7 * 13) % 552;
            for (int index = 0; index < (length); index++) {
                var number = (index * 13 + index / 17 * 31 + packet * 7) % 256;
                frame[index] = ((index % 47 == 7) ? (192) : (number));
            }
            var encoded_size = write_frame(length);
            digest = decode_frame(encoded_size, digest);
        }
        return digest;
    }
}
