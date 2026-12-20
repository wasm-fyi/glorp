using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] values = new int[1155];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int track = 0; track < (41); track++) {
            for (int sample = 0; sample < (1155); sample++) {
                var period = (sample + track * 7) % 89;
                var triangle = ((period < 44) ? (period) : (88 - period));
                var spike = ((sample % 79 == track) ? (800) : (0));
                values[sample] = triangle * 23 + (sample / 61 * 7 + track) % 29 + spike;
            }
            var anchor = 0;
            for (int bucket = 0; bucket < (64); bucket++) {
                var start = 1 + bucket * 18;
                var next_bucket = start + 18;
                var mean_x = 0;
                var mean_y = 0;
                var samples = 0;
                for (int i = next_bucket; i < (next_bucket + 18); i++) {
                    if (i < 1155) {
                        mean_x += i;
                        mean_y += values[i];
                        samples++;
                    }
                }
                var best = start;
                var best_area = -1;
                for (int i = start; i < (next_bucket); i++) {
                    var signed_area = (i - anchor) * (mean_y - samples * values[anchor]) - (values[i] - values[anchor]) * (mean_x - samples * anchor);
                    var area = ((signed_area < 0) ? (-signed_area) : (signed_area));
                    if (area > best_area) {
                        best = i;
                        best_area = area;
                    }
                }
                digest = (digest * 31 + best * 7 + values[best]) % 16777213;
                anchor = best;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
