using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] pages = new int[27];
    private static readonly int[] accessed = new int[27];
    private static readonly int[] dirty = new int[27];
    private static readonly int[] owner = new int[176];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int tenant = 0; tenant < (53); tenant++) {
            for (int i = 0; i < (176); i++) {
                owner[i] = -1;
            }
            for (int i = 0; i < (27); i++) {
                pages[i] = -1;
                accessed[i] = 0;
                dirty[i] = 0;
            }
            var hand = 0;
            for (int operation = 0; operation < (2411); operation++) {
                var phase = (operation / 113 + tenant * 5) % 8;
                var page = (phase * 17 + operation * 13 + operation / 41 * 31) % 176;
                var entry = owner[page];
                var outcome = 1;
                if (entry < 0) {
                    outcome = 5;
                    while (accessed[hand] != 0) {
                        accessed[hand] = 0;
                        hand = (hand + 1) % 27;
                    }
                    entry = hand;
                    if (pages[entry] >= 0) {
                        owner[pages[entry]] = -1;
                        if (dirty[entry] != 0) {
                            outcome += 17;
                        }
                    }
                    dirty[entry] = 0;
                    pages[entry] = page;
                    owner[page] = entry;
                    hand = (hand + 1) % 27;
                }
                accessed[entry] = 1;
                if ((operation + tenant * 7) % 31 < 7) {
                    dirty[entry] = 1;
                }
                digest = (digest * 31 + 11 * page + 7 * outcome + hand) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
