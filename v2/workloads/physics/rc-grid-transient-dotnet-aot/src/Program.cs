using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] voltage = new int[156];
    private static readonly int[] next_voltage = new int[156];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int board = 0; board < (53); board++) {
            for (int node = 0; node < (156); node++) {
                voltage[node] = 0;
            }
            for (int tick = 0; tick < (152); tick++) {
                var supply = ((tick % 41 < 26) ? (950 + board * 17) : (140 + board * 3));
                for (int node = 0; node < (156); node++) {
                    var row = node / 13;
                    var column = node % 13;
                    var nv = voltage[node];
                    var left = ((column == 0) ? (supply) : (voltage[node - 1]));
                    var right = ((column == 12) ? (0) : (voltage[node + 1]));
                    var up = ((row == 0) ? (nv) : (voltage[node - 13]));
                    var down = ((row == 11) ? (nv) : (voltage[node + 13]));
                    var lateral = 1 + (node * 7 + board) % 3;
                    var vertical = 1 + (node * 17 + board * 13) % 3;
                    var capacitance = 15 + (board * 19 + node * 5) % 21;
                    var divisor = capacitance + 2 * lateral + 2 * vertical;
                    next_voltage[node] = (capacitance * nv + lateral * (left + right) +
                        vertical * (up + down)) / divisor;
                }
                for (int node = 0; node < (156); node++) {
                    voltage[node] = next_voltage[node];
                }
                if (tick % 7 == 0) {
                    var drop = voltage[36] + voltage[75] * 2 + voltage[91] * 3 + voltage[142] * 5;
                    digest = (digest * 31 + 17 * drop + tick) % 16777213;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
