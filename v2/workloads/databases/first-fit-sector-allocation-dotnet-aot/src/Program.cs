using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] occupied = new int[640];
    private static readonly int[] origins = new int[71];
    private static readonly int[] lengths = new int[71];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int volume = 0; volume < (31); volume++) {
            for (int i = 0; i < (640); i++) {
                occupied[i] = 0;
            }
            for (int handle = 0; handle < (71); handle++) {
                lengths[handle] = 0;
            }
            for (int fixture_event = 0; fixture_event < (1196); fixture_event++) {
                var handle = (fixture_event * 19 + fixture_event / 71 * 17 + volume * 11) % 71;
                for (int sector = origins[handle]; sector < (origins[handle] + lengths[handle]); sector++) {
                    occupied[sector] = 0;
                }
                lengths[handle] = 0;
                if ((fixture_event + volume * 7) % 11 < 3) {
                    digest = (digest * 31 + handle + 1) % 16777213;
                    continue;
                }
                var span = 2 + (fixture_event * 31 + volume * 19 + fixture_event / 59 * 7) % 33;
                var free = 0;
                var start = -1;
                for (int sector = 0; sector < (640); sector++) {
                    if (occupied[sector] == 0) {
                        free++;
                        if (free == span) {
                            start = sector - span + 1;
                            break;
                        }
                    } else {
                        free = 0;
                    }
                }
                if (start >= 0) {
                    origins[handle] = start;
                    lengths[handle] = span;
                    for (int sector = start; sector < (start + span); sector++) {
                        occupied[sector] = 1;
                    }
                }
                digest = (digest * 31 + 7 * (start + 1) + 13 * span + handle) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
