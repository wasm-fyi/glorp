using System.Runtime.CompilerServices;

internal static class BasinDispatch {
    private static readonly int[] x = new int[12];
    private static readonly int[] y = new int[12];
    private static readonly int[] crossing = new int[12];
    private static readonly int[] raster = new int[4608];

    private static void blend(int asset, int layer) {
        int cx = 38 + (asset * 7 + layer * 3) % 18;
        int cy = 18 + (asset * 7 + layer * 5) % 12;
        int outer = 10 + (asset * 11 + layer * 7) % 17;
        int inner = 4 + (asset * 13 + layer * 2) % 8;
        x[0] = cx - outer;
        y[0] = cy - 2;
        x[1] = cx - inner;
        y[1] = cy - 4;
        x[2] = cx - outer * 2 / 3;
        y[2] = cy - outer * 2 / 3;
        x[3] = cx;
        y[3] = cy - inner;
        x[4] = cx + outer * 2 / 3;
        y[4] = cy - outer * 2 / 3;
        x[5] = cx + inner;
        y[5] = cy - 3;
        x[6] = cx + outer;
        y[6] = cy;
        x[7] = cx + inner;
        y[7] = cy + 3;
        x[8] = cx + outer * 2 / 3;
        y[8] = cy + outer * 2 / 3;
        x[9] = cx;
        y[9] = cy + inner;
        x[10] = cx - outer * 2 / 3;
        y[10] = cy + outer * 2 / 3;
        x[11] = cx - inner;
        y[11] = cy + 4;
        int opacity = 47 + (asset * 5 + layer * 23) % 128;
        int foreground = 64 + (asset * 13 + layer * 31) % 192;

        // Scan at pixel centers. Keep an upper-exclusive edge interval so
        // shared vertices do not count twice in the even-odd fill rule.
        for (int row = 0; row < 48; row++) {
            int hits = 0;
            int ordinate = row * 2 + 1;
            for (int edge = 0; edge < 12; edge++) {
                int next = (edge + 1) % 12;
                int lower = edge;
                int upper = next;
                if (y[lower] > y[upper]) {
                    lower = next;
                    upper = edge;
                }
                if (2 * y[lower] <= ordinate && ordinate < 2 * y[upper]) {
                    int height = 2 * (y[upper] - y[lower]);
                    // The left endpoint is the first pixel center >= x.
                    int numerator = 2 * x[lower] * height
                        + 2 * (x[upper] - x[lower]) * (ordinate - 2 * y[lower]);
                    int boundary = (numerator + height - 1) / (2 * height);
                    int spot = hits;
                    while (spot > 0 && boundary < crossing[spot - 1]) {
                        crossing[spot] = crossing[spot - 1];
                        spot--;
                    }
                    crossing[spot] = boundary;
                    hits++;
                }
            }
            int leftEdge = 0;
            while (leftEdge + 1 < hits) {
                for (int column = crossing[leftEdge]; column < crossing[leftEdge + 1]; column++) {
                    int cell = row * 96 + column;
                    raster[cell] = (raster[cell] * (255 - opacity) + foreground * opacity + 127) / 255;
                }
                leftEdge += 2;
            }
        }
    }

    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
        int digest = 17;
        for (int asset = 0; asset < 31; asset++) {
            for (int cell = 0; cell < 4608; cell++) {
                raster[cell] = (cell % 96 * 3 + cell / 96 * 7 + asset * 13) % 53;
            }
            for (int layer = 0; layer < 8; layer++) {
                blend(asset, layer);
            }
            for (int cell = 0; cell < 4608; cell++) {
                digest = (digest * 31 + raster[cell] + cell % 17) % 16777213;
            }
        }
        return digest;
    }

    public static int Main() => Reconcile();
}
