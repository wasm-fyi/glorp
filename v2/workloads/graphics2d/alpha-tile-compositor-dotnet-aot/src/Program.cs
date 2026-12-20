using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] tile = new int[1536];


    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        var digest = 17;
        for (int view = 0; view < (37); view++) {
            for (int pixel = 0; pixel < (1536); pixel++) {
                tile[pixel] = 19 + (pixel % 48 * 3 + pixel / 48 * 11 + view) % 43;
            }
            for (int layer = 0; layer < (6); layer++) {
                var left = (view * 13 + layer * 5) % 44 - 7;
                var top = (view * 5 + layer * 11) % 36 - 9;
                var width = 10 + (view + layer * 9) % 21;
                var height = 8 + (view * 7 + layer * 3) % 18;
                for (int y = 0; y < (32); y++) {
                    if (y < top || y >= top + height) {
                        continue;
                    }
                    for (int x = 0; x < (48); x++) {
                        if (x < left || x >= left + width) {
                            continue;
                        }
                        var distance = (x - left) * 11 + (y - top) * 29;
                        var alpha = 48 + (distance + layer * 19) % 172;
                        var luma = 61 + (layer * 41 + distance * 3) % 195;
                        var pixel = y * 48 + x;
                        tile[pixel] = (alpha * luma + (255 - alpha) * tile[pixel] + 127) / 255;
                    }
                }
            }
            for (int sample = 0; sample < (1536); sample++) {
                digest = (digest * 31 + tile[sample] + sample % 67) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
