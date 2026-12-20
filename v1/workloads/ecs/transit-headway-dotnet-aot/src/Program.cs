using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] waiting = new int[288];
    private static readonly int[] release = new int[288];
    private static readonly int[] stop = new int[384];
    private static readonly int[] travel = new int[384];
    private static readonly int[] riders = new int[384];
    private static readonly int[] revenue = new int[384];

    private static int lesser(int first, int second) {
        return first < second ? first : second;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        for (int station = 0; station < 288; station++) {
            waiting[station] = 0;
            release[station] = 0;
        }
        for (int train = 0; train < 384; train++) {
            stop[train] = train / 12 % 24;
            travel[train] = 7 * train % 19;
            riders[train] = train % 43;
            revenue[train] = 0;
        }
        int checksum = 17;
        for (int tick = 0; tick < 72; tick++) {
            int phase = 17;
            for (int station = 0; station < 288; station++) {
                waiting[station] += (17 * station + 31 * tick + 13 * (tick / 7)) % 19;
            }
            for (int train = 0; train < 384; train++) {
                int line = train % 12;
                int station = 24 * line + stop[train];
                int capacity = 43 + train % 35;
                if (travel[train] > 0) {
                    travel[train]--;
                } else if (tick >= release[station]) {
                    int alighting = lesser(riders[train], (11 * tick + 17 * stop[train] + riders[train]) % 21);
                    riders[train] -= alighting;
                    int boarding = lesser(capacity - riders[train], waiting[station]);
                    riders[train] += boarding;
                    revenue[train] += boarding * (2 + line % 4);
                    waiting[station] -= boarding;
                    release[station] = tick + 1 + boarding / 17;
                    travel[train] = 2 + (19 * station + line) % 9 + boarding / 12;
                    stop[train] = (stop[train] + 1) % 24;
                }
                phase = (31 * phase + 7 * riders[train] + revenue[train] + 13 * stop[train] + travel[train]) % 16777213;
            }
            for (int station = 0; station < 288; station++) {
                phase = (31 * phase + waiting[station]) % 16777213;
            }
            checksum = (31 * checksum + phase) % 16777213;
        }
        return checksum;
    }

    public static int Main() => Reconcile();
}
