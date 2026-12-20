using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] scan = new int[9500];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int probe = 0; probe < (31); probe++) {
            var calibration = 230 + 7 * probe;
            for (int sample = 0; sample < (9500); sample++) {
                var regime = (sample / 313 + probe * 7) % 11;
                var offset = ((regime < 4) ? (12 + probe % 7) : (((regime < 7) ? (-(11 + probe % 7)) : (0))));
                scan[sample] = calibration + offset + (sample * 17 + probe * 11 + sample / 43 * 13) % 23 - 11;
            }
            var upper = 0;
            var lower = 0;
            var last_report = -40;
            for (int i = 0; i < (9500); i++) {
                var deviation = scan[i] - calibration;
                upper += deviation - 4;
                lower -= deviation + 4;
                if (upper < 0) {
                    upper = 0;
                }
                if (lower < 0) {
                    lower = 0;
                }
                if (i - last_report >= 35 && (upper >= 84 || lower >= 84)) {
                    var direction = ((upper > lower) ? (1) : (2));
                    digest = (digest * 31 + i * 3 + 11 * direction + (upper + lower) % 17) % 16777213;
                    upper = 0;
                    lower = 0;
                    last_report = i;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
