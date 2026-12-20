using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] remaining = new int[384];
    private static readonly int[] due = new int[384];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var issued = 0;
        var completed = 0;
        var expired = 0;
        var digest = 17;
        for (int tick = 0; tick < (980); tick++) {
            if (tick < 900 && tick % 7 < 2) {
                var bursts = ((tick % 47 < 4) ? (2) : (1));
                for (int lane = 0; lane < (bursts); lane++) {
                    remaining[issued] = 1 + (tick * 13 + lane * 3) % 7;
                    due[issued] = tick + 5 + (tick * 17 + lane * 11) % 46;
                    issued++;
                }
            }
            var job = -1;
            for (int i = 0; i < (issued); i++) {
                if (remaining[i] > 0) {
                    if (due[i] < tick) {
                        remaining[i] = 0;
                        expired++;
                    } else if (job < 0 || due[i] < due[job]) {
                        job = i;
                    }
                }
            }
            if (job >= 0) {
                remaining[job]--;
                if (remaining[job] == 0) {
                    completed++;
                    digest = (digest * 31 + job * 13 + tick) % 16777213;
                }
            }
        }
        return (digest * 31 + completed * 17 + expired * 43) % 16777213;
    }

    public static int Main() => Reconcile();
}
