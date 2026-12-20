using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] cargo = new int[3072];
    private static readonly int[] destination = new int[3072];
    private static readonly int[] urgency = new int[3072];
    private static readonly int[] lane = new int[3072];
    private static readonly int[] distance = new int[3072];
    private static readonly int[] fuel = new int[3072];
    private static readonly int[] delay = new int[3072];
    private static readonly int[] rejects = new int[3072];

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        for (int shipment = 0; shipment < 3072; shipment++) {
            cargo[shipment] = shipment * 41 % 113 + 1;
            destination[shipment] = shipment / 7 % 12;
            urgency[shipment] = shipment / 11 % 9;
            lane[shipment] = shipment % 12;
            distance[shipment] = shipment * 11 % 111;
            fuel[shipment] = 83 + shipment % 79;
            delay[shipment] = shipment % 5;
            rejects[shipment] = 0;
        }
        int checksum = 17;
        for (int tick = 0; tick < 72; tick++) {
            int phase = 17 + tick;
            for (int i = 0; i < 3072; i++) {
                if (delay[i] == 0) {
                    int consumption = (cargo[i] + 3 * lane[i] + tick) % 13 + 1;
                    if (consumption > fuel[i]) {
                        fuel[i] = 91 + cargo[i] % 17;
                    } else {
                        fuel[i] -= consumption;
                        int travel = distance[i] + urgency[i] + 1;
                        lane[i] = (lane[i] + travel / 120 * (1 + urgency[i] % 3)) % 12;
                        distance[i] = travel % 120;
                    }
                }
                if (delay[i] != 0) {
                    delay[i]--;
                } else if (lane[i] == destination[i] && distance[i] < 16) {
                    int ticket = (tick + fuel[i] + urgency[i]) % 7;
                    if (ticket < 2) {
                        delay[i] = 2 + ticket;
                        rejects[i]++;
                    } else {
                        destination[i] = (destination[i] + 5) % 12;
                        urgency[i] = (urgency[i] + 2) % 9;
                        cargo[i] = (cargo[i] * 11 + ticket) % 113 + 1;
                    }
                }
                int reading = distance[i] + 7 * lane[i] + 11 * rejects[i] + cargo[i] + 5 * destination[i];
                phase = (31 * phase + reading) % 16777213;
            }
            checksum = (31 * checksum + phase) % 16777213;
        }
        return checksum;
    }

    public static int Main() => Reconcile();
}
