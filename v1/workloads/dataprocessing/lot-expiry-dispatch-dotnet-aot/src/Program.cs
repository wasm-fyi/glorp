using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] quantity = new int[128];
    private static readonly int[] expiry = new int[128];
    private static readonly int[] item = new int[128];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int shipment = 0; shipment < (43); shipment++) {
            var issued = 0;
            var spoiled = 0;
            for (int day = 0; day < (76); day++) {
                if (day < 65 && day % 4 != 3) {
                    var loads = (((day + shipment) % 7 < 2) ? (2) : (1));
                    for (int lane = 0; lane < (loads); lane++) {
                        quantity[issued] = 5 + (day * 7 + lane * 13 + shipment * 3) % 29;
                        expiry[issued] = day + 2 + (day * 11 + lane * 7 + shipment * 17) % 12;
                        item[issued] = (day * 3 + lane * 7 + shipment) % 5;
                        issued++;
                    }
                }
                for (int lot = 0; lot < (issued); lot++) {
                    if (expiry[lot] < day && quantity[lot] > 0) {
                        spoiled += quantity[lot];
                        quantity[lot] = 0;
                    }
                }
                var product = (day * 3 + day / 9 + shipment * 7) % 5;
                var asked = (day * 31 + shipment * 11) % 23;
                var requested = asked;
                while (requested > 0) {
                    var candidate = -1;
                    for (int lot = 0; lot < (issued); lot++) {
                        if (item[lot] == product && quantity[lot] > 0) {
                            if (candidate < 0 || expiry[lot] < expiry[candidate]) {
                                candidate = lot;
                            }
                        }
                    }
                    if (candidate < 0) {
                        break;
                    }
                    var used = ((quantity[candidate] > requested) ? (requested) : (quantity[candidate]));
                    quantity[candidate] -= used;
                    requested -= used;
                    digest = (digest * 31 + 7 * candidate + used * 3 + 11 * product) % 16777213;
                }
                digest = (digest * 31 + requested * 27 + spoiled + day) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
