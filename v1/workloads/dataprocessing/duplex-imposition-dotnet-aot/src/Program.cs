using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] sides = new int[176];


    private static int sheet_page(int index, int pages) {
        return ((index < pages) ? (index + 1) : (0));
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int order = 0; order < (131); order++) {
            var page_count = 5 + (order * 47 + order / 7 * 31) % 158;
            var written = 0;
            var start = 0;
            while (start < page_count) {
                var left = page_count - start;
                var max_signature = ((order % 5 < 2) ? (24) : (32));
                var pages = ((left < max_signature) ? (left) : (max_signature));
                var padded = ((pages + 3) / 4) * 4;
                for (int sheet = 0; sheet < (padded / 4); sheet++) {
                    var lo = sheet * 2;
                    var hi = padded - 1 - lo;
                    var a = sheet_page(hi, pages);
                    var b = sheet_page(lo, pages);
                    var c = sheet_page(lo + 1, pages);
                    var d = sheet_page(hi - 1, pages);
                    sides[written] = ((a == 0) ? (0) : (a + start));
                    sides[written + 1] = ((b == 0) ? (0) : (b + start));
                    if (order % 3 == 1) {
                        sides[written + 2] = ((d == 0) ? (0) : (d + start));
                        sides[written + 3] = ((c == 0) ? (0) : (c + start));
                    } else {
                        sides[written + 2] = ((c == 0) ? (0) : (c + start));
                        sides[written + 3] = ((d == 0) ? (0) : (d + start));
                    }
                    written += 4;
                }
                start += pages;
            }
            for (int side = 0; side < (written); side++) {
                digest = (digest * 31 + sides[side] * 5 + side % 4) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
