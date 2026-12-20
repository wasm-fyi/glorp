using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] real_part = new int[1752];
    private static readonly int[] imag_part = new int[1752];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int burst = 0; burst < (47); burst++) {
            var baseline_i = (burst * 13) % 31 - 15;
            var baseline_q = (burst * 17) % 29 - 14;
            for (int i = 0; i < (1752); i++) {
                var symbol = (i * 57 + i / 19 * 37 + burst * 31) % 16;
                var expected_i = ((i < 32) ? (-54) : (36 * (symbol % 4) - 54));
                var expected_q = ((i < 32) ? (54) : (36 * (symbol / 4) - 54));
                var offset_i = (i * 13 + burst * 17 + i / 11 * 3) % 29 - 14;
                var offset_q = (i * 7 + burst * 19 + i / 31 * 3) % 27 - 13;
                real_part[i] = expected_i + baseline_i + offset_i;
                imag_part[i] = expected_q + baseline_q + offset_q;
            }
            var mean_i = 0;
            var mean_q = 0;
            for (int pilot = 0; pilot < (32); pilot++) {
                mean_i += real_part[pilot] + 54;
                mean_q += imag_part[pilot] - 54;
            }
            mean_i /= 32;
            mean_q /= 32;
            for (int i = 32; i < (1752); i++) {
                var measured_i = real_part[i] - mean_i;
                var measured_q = imag_part[i] - mean_q;
                var best = 99999;
                var label = 0;
                for (int symbol = 0; symbol < (16); symbol++) {
                    var dx = measured_i - (36 * (symbol % 4) - 54);
                    var dy = measured_q - (36 * (symbol / 4) - 54);
                    var distance = dx * dx + dy * dy;
                    if (distance < best) {
                        best = distance;
                        label = symbol;
                    }
                }
                digest = (digest * 31 + label * 7 + best % 101) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
