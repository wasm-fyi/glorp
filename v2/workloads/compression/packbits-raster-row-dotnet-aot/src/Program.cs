using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] scan = new int[510];
    private static readonly int[] packed = new int[1024];


    private static int run_at(int start) {
        var length = 1;
        while (length < 128 && start + length < 510 && scan[start] == scan[start + length]) {
            length++;
        }
        return length;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int row = 0; row < (131); row++) {
            for (int pixel = 0; pixel < (510); pixel++) {
                var band = (pixel / 37 + row * 3) % 7;
                scan[pixel] = ((band < 4) ? ((band * 39 + row / 9) % 256) : ((pixel * 13 + row * 29 + pixel / 3) % 256));
            }
            var source = 0;
            var encoded = 0;
            while (source < 510) {
                var repeated = run_at(source);
                if (repeated >= 3) {
                    packed[encoded] = 257 - repeated;
                    packed[encoded + 1] = scan[source];
                    encoded += 2;
                    source += repeated;
                } else {
                    var literals = 0;
                    while (literals < 128 && source + literals < 510 && run_at(source + literals) < 3) {
                        literals++;
                    }
                    packed[encoded] = literals - 1;
                    encoded++;
                    for (int i = 0; i < (literals); i++) {
                        packed[encoded + i] = scan[source + i];
                    }
                    encoded += literals;
                    source += literals;
                }
            }

            var consumed = 0;
            var decoded = 0;
            while (consumed < encoded) {
                var header = packed[consumed];
                consumed++;
                if (header >= 129) {
                    for (int iteration_0 = 0; iteration_0 < ((257 - header)); iteration_0++) {
                        var value = packed[consumed];
                        if (scan[decoded] != value) {
                            return -1;
                        }
                        digest = (digest * 31 + value + decoded % 17) % 16777213;
                        decoded++;
                    }
                    consumed++;
                } else {
                    for (int iteration_1 = 0; iteration_1 < ((header + 1)); iteration_1++) {
                        var value = packed[consumed];
                        if (scan[decoded] != value) {
                            return -1;
                        }
                        digest = (digest * 31 + value + decoded % 17) % 16777213;
                        consumed++;
                        decoded++;
                    }
                }
            }
            digest = (digest * 31 + encoded * 7 + decoded) % 16777213;
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
