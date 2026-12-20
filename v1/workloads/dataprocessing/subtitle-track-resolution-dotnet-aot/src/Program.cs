using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] start = new int[385];
    private static readonly int[] finish = new int[385];
    private static readonly int[] rank = new int[385];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int programme = 0; programme < (31); programme++) {
            for (int cue = 0; cue < (385); cue++) {
                start[cue] = (cue * 23 + cue / 13 * (19 + programme)) % 2951;
                finish[cue] = start[cue] + 12 + (cue * 7 + programme * 17) % 111;
                var style = (cue + programme) % 4;
                rank[cue] = style * 3 + (cue / 7 + programme) % 3;
            }
            var active = -1;
            for (int frame = 0; frame < (3100); frame++) {
                var best = -1;
                for (int cue = 0; cue < (385); cue++) {
                    if (start[cue] <= frame && frame < finish[cue]) {
                        if (best < 0 || rank[cue] < rank[best] || (rank[cue] == rank[best] && start[cue] > start[best])) {
                            best = cue;
                        }
                    }
                }
                if (best != active) {
                    digest = (digest * 31 + 13 * (best + 1) + frame) % 16777213;
                    active = best;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
