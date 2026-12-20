using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] begin_at = new int[37];
    private static readonly int[] end_at = new int[37];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int request = 0; request < (551); request++) {
            var size = 1700 + (request * 31 + request / 17 * 41) % 9711;
            var valid = 0;
            for (int range_index = 0; range_index < (37); range_index++) {
                var span = 17 + (range_index * 43 + request * 7) % 510;
                var start = (range_index * 187 + request * 301) % (size + 870);
                var finish = start + span;
                if ((range_index + request) % 13 == 1) {
                    start = size - span;
                    finish = size;
                } else if ((range_index - request) % 11 == 0) {
                    finish = size;
                }
                if (start >= size) {
                    continue;
                }
                if (start < 0) {
                    start = 0;
                }
                if (finish > size) {
                    finish = size;
                }
                var slot = valid;
                while (slot > 0 && begin_at[slot - 1] > start) {
                    begin_at[slot] = begin_at[slot - 1];
                    end_at[slot] = end_at[slot - 1];
                    slot--;
                }
                begin_at[slot] = start;
                end_at[slot] = finish;
                valid++;
            }
            var index = 0;
            while (index < valid) {
                var from = begin_at[index];
                var to = end_at[index];
                index++;
                while (index < valid && begin_at[index] <= to) {
                    if (end_at[index] > to) {
                        to = end_at[index];
                    }
                    index++;
                }
                digest = (digest * 31 + 3 * from + 7 * (to - from)) % 16777213;
            }
            digest = (digest * 31 + size + valid) % 16777213;
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
