using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] links = new int[108];
    private static readonly int[] assigned = new int[9];
    private static readonly int[] explored = new int[9];


    private static bool augment(int item, int tag) {
        for (int crate = 0; crate < (9); crate++) {
            if (links[item * 9 + crate] == 0 || explored[crate] == tag) {
                continue;
            }
            explored[crate] = tag;
            var before = assigned[crate];
            if (before == -1 || augment(before, tag)) {
                assigned[crate] = item;
                return true;
            }
        }
        return false;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int load = 0; load < (628); load++) {
            for (int crate = 0; crate < (9); crate++) {
                assigned[crate] = -1;
                explored[crate] = 0;
            }
            for (int item = 0; item < (12); item++) {
                for (int crate = 0; crate < (9); crate++) {
                    var compatible = (item * 7 + crate * 19 + load * 3 + item * crate) % 43 < 6 + (load / 31 + crate) % 12;
                    links[item * 9 + crate] = ((compatible) ? (1) : (0));
                }
            }
            var placed = 0;
            for (int item = 0; item < (12); item++) {
                if (augment(item, item + 1)) {
                    placed++;
                }
                digest = (digest * 31 + 7 * placed + item) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
