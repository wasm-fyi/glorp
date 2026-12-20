using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] page_lines = new int[256];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int chapter = 0; chapter < (47); chapter++) {
            var page = 0;
            var occupied = 0;
            var max_lines = 29 + chapter % 12;
            for (int paragraph = 0; paragraph < (150); paragraph++) {
                var lines = 2 + (paragraph * 17 + paragraph / 7 * 29 + chapter * 17) % 52;
                while (lines > 0) {
                    var left = max_lines - occupied;
                    if (left < 2) {
                        page_lines[page] = occupied;
                        page++;
                        occupied = 0;
                        continue;
                    }
                    if (lines <= left) {
                        occupied += lines;
                        lines = 0;
                    } else {
                        var take = ((lines - left == 1) ? (left - 1) : (left));
                        if (take >= 2) {
                            occupied += take;
                            lines -= take;
                        }
                        page_lines[page] = occupied;
                        page++;
                        occupied = 0;
                    }
                }
                if (occupied > 0 && occupied < max_lines) {
                    occupied++;
                }
            }
            page_lines[page] = occupied;
            for (int index = 0; index < (page + 1); index++) {
                digest = (digest * 31 + 13 * page_lines[index] + index) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
