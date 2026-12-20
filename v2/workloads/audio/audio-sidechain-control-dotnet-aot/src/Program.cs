using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] input = new int[2048];
    private static readonly int[] control = new int[2048];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int take = 0; take < (47); take++) {
            for (int i = 0; i < (2048); i++) {
                var signal = (i * 17 + take * 31 + i / 51 * 5) % 511;
                input[i] = (signal - 255) * 47;
                control[i] = (i * 51 + take * 11 + i / 37 * 29) % 20001;
            }
            var envelope = 0;
            var gain = 4096;
            for (int i = 0; i < (2048); i++) {
                var weight = ((control[i] > envelope) ? (5) : (71));
                envelope = (envelope * weight + control[i] * (72 - weight)) / 72;
                var threshold = 2400 + take * 71 % 2900;
                var desired = 4096;
                if (envelope > threshold) {
                    desired = (threshold + (envelope - threshold) / 4) * 4096 / envelope;
                }
                var balance = ((desired < gain) ? (2) : (15));
                gain = (gain * balance + desired * (16 - balance)) / 16;
                var sample = input[i] * gain / 4096;
                digest = (digest * 31 + sample + 16000 + envelope % 111) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
