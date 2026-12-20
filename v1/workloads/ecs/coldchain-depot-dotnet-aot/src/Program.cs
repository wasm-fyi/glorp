using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] temperature = new int[1344];
    private static readonly int[] quantity = new int[1344];
    private static readonly int[] age = new int[1344];
    private static readonly int[] spoiled = new int[1344];
    private static readonly int[] shipped = new int[1344];
    private static readonly int[] budget = new int[24];

    private static int lesser(int first, int second) {
        return first < second ? first : second;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        for (int room = 0; room < 1344; room++) {
            temperature[room] = 10 + 11 * room % 21;
            quantity[room] = 30 + 19 * room % 65;
            age[room] = room % 7;
            spoiled[room] = 0;
            shipped[room] = 0;
        }
        int checksum = 17;
        for (int tick = 0; tick < 72; tick++) {
            for (int depot = 0; depot < 24; depot++) {
                budget[depot] = 130 + (37 * depot + 29 * tick) % 613;
            }
            int digest = 17 + tick;
            for (int room = 0; room < 1344; room++) {
                int depot = room % 24;
                int desired = 11 + room % 13;
                temperature[room] += (17 * depot + 11 * tick + quantity[room]) % 15 + quantity[room] / 24;
                int need = temperature[room] > desired ? temperature[room] - desired : 0;
                int cooling = lesser(need, lesser(17, budget[depot]));
                budget[depot] -= cooling;
                temperature[room] -= cooling;
                age[room]++;
                if (temperature[room] > 30 && age[room] > 4) {
                    int waste = lesser(1 + (temperature[room] - 28) / 2, quantity[room]);
                    quantity[room] -= waste;
                    spoiled[room] += waste;
                }
                if ((depot + age[room]) % 7 == 0) {
                    int outbound = lesser((7 * tick + 11 * depot) % 29, quantity[room]);
                    quantity[room] -= outbound;
                    shipped[room] += outbound;
                }
                if (quantity[room] < 12) {
                    quantity[room] = 30 + (13 * depot + 17 * tick) % 65;
                    age[room] = 0;
                }
                int result = temperature[room] + 3 * quantity[room] + 7 * spoiled[room] + 13 * shipped[room] + cooling;
                digest = (31 * digest + result) % 16777213;
            }
            for (int depot = 0; depot < 24; depot++) {
                digest = (31 * digest + budget[depot]) % 16777213;
            }
            checksum = (31 * checksum + digest) % 16777213;
        }
        return checksum;
    }

    public static int Main() => Reconcile();
}
