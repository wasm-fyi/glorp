using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] energy = new int[3072];
    private static readonly int[] outages = new int[3072];
    private static readonly int[] delivered = new int[3072];

    private static int lesser(int first, int second) {
        return first < second ? first : second;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        for (int site = 0; site < 3072; site++) {
            energy[site] = 7 * site % 49;
            outages[site] = 0;
            delivered[site] = 0;
        }
        int checksum = 17;
        for (int tick = 0; tick < 72; tick++) {
            for (int bus = 0; bus < 32; bus++) {
                int cloud = (7 * bus + 29 * tick + 3 * (tick / 9)) % 73;
                int available = 0;
                for (int connection = 0; connection < 96; connection++) {
                    int site = bus + 32 * connection;
                    int exposure = 100 - cloud - 17 * site % 32;
                    if (exposure > 0) {
                        available += (13 * site % 61) * exposure / 100;
                    }
                    if (cloud > 50) {
                        int discharge = lesser(3 + site % 11, energy[site]);
                        energy[site] -= discharge;
                        available += discharge;
                    }
                }
                // For each bus, serve essential customers first and preserve
                // connection ordering within each priority class.
                for (int priority = 0; priority < 2; priority++) {
                    for (int connection = 0; connection < 96; connection++) {
                        int site = bus + 32 * connection;
                        int essential = site / 32 % 3 == 0 ? 0 : 1;
                        if (essential == priority) {
                            int demand = 2 + 7 * site % 31 + (7 * tick + bus) % 12;
                            delivered[site] = lesser(demand, available);
                            if (delivered[site] < demand) {
                                outages[site]++;
                            }
                            available -= delivered[site];
                        }
                    }
                }
                for (int connection = 0; connection < 96; connection++) {
                    int site = bus + 32 * connection;
                    int storage = 49 + site % 43 - energy[site];
                    int charge = lesser(storage, lesser(3 + site % 11, available));
                    energy[site] += charge;
                    available -= charge;
                }
            }
            int phase = 17 + tick;
            for (int site = 0; site < 3072; site++) {
                phase = (31 * phase + 13 * energy[site] + 17 * outages[site] + 7 * delivered[site]) % 16777213;
            }
            checksum = (31 * checksum + phase) % 16777213;
        }
        return checksum;
    }

    public static int Main() => Reconcile();
}
