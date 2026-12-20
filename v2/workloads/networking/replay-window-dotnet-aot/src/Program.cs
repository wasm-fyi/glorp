using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] seen = new int[768];
    private static readonly int[] high = new int[16];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        for (int i = 0; i < (768); i++) {
            seen[i] = -1;
        }
        for (int i = 0; i < (16); i++) {
            high[i] = 65515 + i;
        }

        var digest = 17;
        for (int tick = 0; tick < (4832); tick++) {
            var lane = (tick * 13 + tick / 21) % 16;
            var absolute = 65500 + tick / 5 + lane;
            if (tick % 11 < 3) {
                absolute -= (tick * 9) % 55;
            }
            var wire = absolute % 65536;
            var center = high[lane];
            var offset = (wire - center % 65536 + 98304) % 65536 - 32768;
            var sequence = center + offset;
            var status = 1;
            if (offset <= -48) {
                status = 3;
            } else {
                var slot = lane * 48 + sequence % 48;
                if (seen[slot] == sequence) {
                    status = 2;
                } else {
                    seen[slot] = sequence;
                    if (sequence > center) {
                        high[lane] = sequence;
                    }
                }
            }
            digest = (digest * 31 + lane * 3 + status * 113 + wire % 149) % 16777213;
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
