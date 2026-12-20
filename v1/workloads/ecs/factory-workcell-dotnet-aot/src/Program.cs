using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] heat = new int[1024];
    private static readonly int[] remaining = new int[1024];
    private static readonly int[] defects = new int[1024];
    private static readonly int[] completed = new int[1024];
    private static readonly int[] queued = new int[64];

    private static int lesser(int first, int second) {
        return first < second ? first : second;
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        for (int queue = 0; queue < 64; queue++) {
            queued[queue] = 0;
        }
        for (int cell = 0; cell < 1024; cell++) {
            heat[cell] = cell % 31;
            remaining[cell] = cell % 53;
            completed[cell] = 0;
            defects[cell] = 0;
        }
        int checksum = 17;
        for (int tick = 0; tick < 72; tick++) {
            for (int queue = 0; queue < 64; queue++) {
                queued[queue] += (31 * queue + 17 * tick) % 109;
            }
            int phase = 17;
            for (int cell = 0; cell < 1024; cell++) {
                int queue = cell % 64;
                if (heat[cell] >= 90) {
                    heat[cell] -= 18;
                } else {
                    if (remaining[cell] == 0) {
                        remaining[cell] = lesser(queued[queue], 12 + (17 * queue + tick) % 31);
                        queued[queue] -= remaining[cell];
                    }
                    int produced = lesser(remaining[cell], 1 + 7 * cell % 13);
                    remaining[cell] -= produced;
                    if (produced > 0) {
                        heat[cell] += produced + 2;
                        int faults = (3 * heat[cell] + 11 * tick + queue) % (produced + 1);
                        if (heat[cell] < 50) {
                            faults /= 4;
                        }
                        defects[cell] += faults;
                        completed[cell] += produced - faults;
                        queued[(queue + 17) % 64] += faults;
                    } else {
                        heat[cell] /= 2;
                    }
                }
                phase = (31 * phase + remaining[cell] + 3 * completed[cell] + 11 * defects[cell] + 7 * heat[cell]) % 16777213;
            }
            for (int queue = 0; queue < 64; queue++) {
                phase = (31 * phase + queued[queue]) % 16777213;
            }
            checksum = (31 * checksum + phase) % 16777213;
        }
        return checksum;
    }

    public static int Main() => Reconcile();
}
