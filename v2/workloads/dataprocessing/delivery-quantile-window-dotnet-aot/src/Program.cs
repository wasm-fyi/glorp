using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] buckets = new int[257];
    private static readonly int[] recent = new int[91];


    private static void index_change(int value, int delta) {
        var index = value + 1;
        while (index < 257) {
            buckets[index] += delta;
            index += index & -index;
        }
    }

    private static int select_rank(int target) {
        var total = 0;
        var found = 0;
        var step = 128;
        while (step > 0) {
            var position = found + step;
            if (position < 257 && total + buckets[position] < target) {
                found = position;
                total += buckets[position];
            }
            step /= 2;
        }
        return found;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int route = 0; route < (31); route++) {
            for (int index = 0; index < (257); index++) {
                buckets[index] = 0;
            }
            for (int delivery = 0; delivery < (2700); delivery++) {
                var slot = delivery % 91;
                if (delivery >= 91) {
                    index_change(recent[slot], -1);
                }
                var waiting = (route * 7 + delivery / 19 * 13 + delivery * 31) % 83 + ((delivery % 37 < 9) ? (87) : (0));
                recent[slot] = waiting;
                index_change(waiting, 1);
                if (delivery >= 91 - 1 && delivery % 11 == 0) {
                    var percentile = select_rank(82);
                    var median = select_rank(46);
                    digest = (digest * 31 + 19 * percentile + 3 * median) % 16777213;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
