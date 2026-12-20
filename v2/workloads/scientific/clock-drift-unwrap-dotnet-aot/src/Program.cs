using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] phase = new int[9];
    private static readonly int[] times = new int[9];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int node = 0; node < (9); node++) {
            phase[node] = 4030 + 4 * node;
            times[node] = 0;
        }
        for (int epoch = 1; epoch < (733); epoch++) {
            var elapsed = epoch * 83;
            for (int node = 0; node < (9); node++) {
                if ((epoch * 7 + node * 3) % 29 < 4) {
                    continue;
                }
                var offset = 4030 + node * 4 + elapsed * (997 + 2 * node) / 1000;
                var jitter = (epoch * 13 + node * 7) % 9 - 4;
                var reported = (offset + jitter) % 4096;
                var last = phase[node];
                var expected_ticks = elapsed - times[node];
                var prediction = last + expected_ticks;
                var delta = (reported - prediction % 4096 + 6144) % 4096 - 2048;
                var current = prediction + delta;
                phase[node] = current;
                times[node] = elapsed;
                var signal = (current - last) * 17 + 37 * delta + 911;
                digest = (digest * 31 + signal + node) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
