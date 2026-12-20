using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] snow = new int[48];
    private static readonly int[] frozen = new int[48];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int year = 0; year < (33); year++) {
            for (int basin = 0; basin < (48); basin++) {
                snow[basin] = 410 + basin * 13;
                frozen[basin] = 39;
            }
            for (int day = 0; day < (180); day++) {
                var loose_season = day / 6 - 15;
                for (int basin = 0; basin < (48); basin++) {
                    var temp = loose_season + (day * 19 + basin * 13 + year * 17) % 17 - 8 - basin / 11;
                    var rain = (day * 13 + basin * 31 + year * 7 + day / 19 * 11) % 38;
                    var surface = 0;
                    if (temp <= 0) {
                        snow[basin] += rain;
                        var freeze = frozen[basin] - temp;
                        frozen[basin] = ((freeze > 90) ? (90) : (freeze));
                    } else {
                        var potential = temp * (3 + basin % 4) + rain / 3;
                        var thaw = ((potential > frozen[basin]) ? (frozen[basin]) : (potential));
                        frozen[basin] -= thaw;
                        potential -= thaw;
                        var water = ((potential > snow[basin]) ? (snow[basin]) : (potential));
                        snow[basin] -= water;
                        surface = water + rain;
                    }
                    if (day % 3 == 0) {
                        digest = (digest * 31 + surface * 17 + snow[basin] + frozen[basin] * 3) % 16777213;
                    }
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
