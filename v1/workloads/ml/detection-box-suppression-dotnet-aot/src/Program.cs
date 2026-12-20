using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] left = new int[112];
    private static readonly int[] top = new int[112];
    private static readonly int[] wide = new int[112];
    private static readonly int[] high = new int[112];
    private static readonly int[] score = new int[112];


    private static bool overlap(int a, int b) {
        var lo_x = ((left[a] > left[b]) ? (left[a]) : (left[b]));
        var lo_y = ((top[a] > top[b]) ? (top[a]) : (top[b]));
        var edge_a = left[a] + wide[a];
        var edge_b = left[b] + wide[b];
        var hi_x = ((edge_a < edge_b) ? (edge_a) : (edge_b));
        var base_a = top[a] + high[a];
        var base_b = top[b] + high[b];
        var hi_y = ((base_a < base_b) ? (base_a) : (base_b));
        if (hi_x <= lo_x || hi_y <= lo_y) {
            return false;
        }
        var common = (hi_x - lo_x) * (hi_y - lo_y);
        var combined = wide[a] * high[a] + wide[b] * high[b] - common;
        return common * 5 > 2 * combined;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int frame = 0; frame < (157); frame++) {
            for (int candidate = 0; candidate < (112); candidate++) {
                var cluster = candidate % 13;
                left[candidate] = (cluster * 71 + frame * 17) % 190 + candidate / 13 * 2;
                top[candidate] = (cluster * 29 + frame * 41) % 128 + candidate / 13 * 3;
                wide[candidate] = 17 + (candidate * 11 + frame * 7) % 33;
                high[candidate] = 15 + (candidate * 13 + frame * 17) % 34;
                score[candidate] = 1 + (candidate * 29 + frame * 31 + candidate / 11 * 19) % 1000;
            }
            for (int iteration_0 = 0; iteration_0 < (112); iteration_0++) {
                var winner = -1;
                var best = 0;
                for (int candidate = 0; candidate < (112); candidate++) {
                    if (score[candidate] > best) {
                        best = score[candidate];
                        winner = candidate;
                    }
                }
                if (winner < 0) {
                    break;
                }
                digest = (digest * 31 + 3 * winner + 7 * best) % 16777213;
                score[winner] = 0;
                for (int candidate = 0; candidate < (112); candidate++) {
                    if (score[candidate] > 0 && overlap(winner, candidate)) {
                        score[candidate] = 0;
                    }
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
