using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] generation = new int[4096];
    private static readonly int[] dirty = new int[1365];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int scene = 0; scene < (29); scene++) {
            for (int i = 0; i < (4096); i++) {
                generation[i] = 0;
            }
            for (int frame = 1; frame < (87); frame++) {
                for (int change = 0; change < (42); change++) {
                    var x = (change * 71 + frame * 17 + scene * 31) % 64;
                    var y = (change * 11 + frame * 41 + scene * 23) % 64;
                    if (generation[y * 64 + x] == frame) {
                        continue;
                    }
                    generation[y * 64 + x] = frame;
                    var side = 32;
                    var fixture_base = 0;
                    var row = y / 2;
                    var col = x / 2;
                    while (side > 0) {
                        dirty[fixture_base + row * side + col] = frame + scene * 87;
                        fixture_base += side * side;
                        side /= 2;
                        row /= 2;
                        col /= 2;
                    }
                }
                var total = 0;
                for (int i = 0; i < (1365); i++) {
                    if (dirty[i] == frame + scene * 87) {
                        total += 1 + i % 31;
                    }
                }
                digest = (digest * 31 + 13 * total + frame) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
