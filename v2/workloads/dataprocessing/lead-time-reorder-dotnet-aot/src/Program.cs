using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] stock = new int[32];
    private static readonly int[] pipeline = new int[384];
    private static readonly int[] estimate = new int[32];
    private static readonly int[] pending = new int[32];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int scenario = 0; scenario < (53); scenario++) {
            for (int i = 0; i < (384); i++) {
                pipeline[i] = 0;
            }
            for (int part = 0; part < (32); part++) {
                stock[part] = 51 + (part * 7 + scenario * 31) % 63;
                estimate[part] = 96;
                pending[part] = 0;
            }
            for (int day = 0; day < (138); day++) {
                for (int part = 0; part < (32); part++) {
                    var open = part * 12 + day % 12;
                    var arriving = pipeline[open];
                    stock[part] += arriving;
                    pending[part] -= arriving;
                    pipeline[open] = 0;
                    var rush = (((day + part * 3 + scenario) % 37 < 4) ? (15) : (0));
                    var demand = (day * 11 + part * 19 + scenario * 7 + day / 13 * 17) % 21 + rush;
                    var provided = ((stock[part] < demand) ? (stock[part]) : (demand));
                    stock[part] -= provided;
                    estimate[part] = (7 * estimate[part] + demand * 8) / 8;
                    var lead = 2 + (day / 13 + part * 3 + scenario) % 9;
                    var safety = 10 + part % 11;
                    var target = estimate[part] * (lead + 2) / 8 + safety;
                    var position = stock[part] + pending[part];
                    if (position < target) {
                        var packs = (target - position + 7) / 8;
                        var units = packs * 8;
                        var slot = part * 12 + (day + lead) % 12;
                        pipeline[slot] += units;
                        pending[part] += units;
                        digest = (digest * 31 + 7 * units + day) % 16777213;
                    }
                    digest = (digest * 31 + 17 * (demand - provided) + stock[part] + part) % 16777213;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
