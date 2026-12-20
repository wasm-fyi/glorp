using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] disparity = new int[1536];
    private static readonly int[] depth = new int[1536];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int capture = 0; capture < (49); capture++) {
            for (int i = 0; i < (1536); i++) {
                var x = i % 64;
                var y = i / 64;
                var missing = (x * 13 + y * 17 + capture * 5) % 19 < 2;
                disparity[i] = ((missing) ? (0) : (16 + (x * 9 + y * 29 + capture * 31) % 71));
            }
            for (int y = 0; y < (24); y++) {
                for (int x = 0; x < (64); x++) {
                    var i = y * 64 + x;
                    var distance = disparity[i];
                    if (distance == 0 && x > 0 && x < 63) {
                        var left = disparity[i - 1];
                        var right = disparity[i + 1];
                        if (left > 0 && right > 0 && left - right < 24 && right - left < 24) {
                            distance = (left + right + 1) / 2;
                        }
                    }
                    if (distance == 0) {
                        depth[i] = 0;
                    } else {
                        depth[i] = (92160 + distance / 2) / distance;
                    }
                }
            }
            for (int i = 0; i < (1536); i++) {
                if (depth[i] != 0) {
                    var lateral = (i % 64 - 32) * depth[i] / 384;
                    var dig = depth[i] + lateral + 1;
                    digest = (digest * 31 + dig) % 16777213;
                }
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
