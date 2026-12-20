using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] previous = new int[65];
    private static readonly int[] current = new int[65];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var infinity = 1000000;
        var digest = 17;
        for (int sensor = 0; sensor < (91); sensor++) {
            for (int j = 0; j < (65); j++) {
                previous[j] = infinity;
            }
            previous[0] = 0;
            for (int i = 1; i < (65); i++) {
                for (int j = 0; j < (65); j++) {
                    current[j] = infinity;
                }
                var first = ((i > 9) ? (i - 9) : (1));
                var last = ((i < 55) ? (i + 9) : (64));
                var position_a = i + (sensor % 7);
                var a = (position_a * 13 + position_a / 9 * 17 + sensor * 31) % 97;
                for (int j = first; j < (last + 1); j++) {
                    var position_b = j + (sensor + j / 13) % 7;
                    var b = (position_b * 13 + position_b / 9 * 17 + sensor * 31) % 97;
                    var best = previous[j - 1];
                    var cost = best;
                    if (previous[j] + 5 < cost) {
                        cost = previous[j] + 5;
                    }
                    if (current[j - 1] + 5 < cost) {
                        cost = current[j - 1] + 5;
                    }
                    var difference = ((a >= b) ? (a - b) : (b - a));
                    current[j] = cost + difference;
                }
                for (int j = 0; j < (65); j++) {
                    previous[j] = current[j];
                }
            }
            digest = (digest * 31 + 11 * previous[64] + sensor) % 16777213;
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
