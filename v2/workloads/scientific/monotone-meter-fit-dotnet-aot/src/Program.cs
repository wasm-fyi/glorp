using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] sums = new int[40];
    private static readonly int[] weights = new int[40];
    private static readonly int[] spans = new int[40];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int meter = 0; meter < (57); meter++) {
            var blocks = 0;
            for (int reading = 0; reading < (40); reading++) {
                var value = 70 + reading * (5 + meter % 17) + (reading * 37 + meter * 13) % 47 - 23;
                var weight = 1 + (reading * 13 + meter * 7) % 12;
                sums[blocks] = value * weight;
                weights[blocks] = weight;
                spans[blocks] = 1;
                blocks++;
                while (blocks > 1) {
                    var current = blocks - 1;
                    var previous = current - 1;
                    if (sums[previous] * weights[current] <= sums[current] * weights[previous]) {
                        break;
                    }
                    sums[previous] += sums[current];
                    weights[previous] += weights[current];
                    spans[previous] += spans[current];
                    blocks--;
                }
            }
            var sample = 0;
            for (int block = 0; block < (blocks); block++) {
                var value = sums[block] * 128 / weights[block];
                for (int iteration_0 = 0; iteration_0 < (spans[block]); iteration_0++) {
                    digest = (digest * 31 + 7 * value + 11 * sample) % 16777213;
                    sample++;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
