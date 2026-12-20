using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
    private static readonly int[] vertices_x = new int[20];
    private static readonly int[] vertices_y = new int[20];
    private static readonly int[] crossings = new int[20];
    private static readonly int[] coverage = new int[64];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var glyph = 0;
      while (glyph < 48) {
        var vertex = 0;
        while (vertex < 20) {
          var x = 18 + ((vertex * 37 + glyph * 17) % 29);
          var y = 8 + ((vertex * 73 + glyph * 23) % 112);
          if (vertex % 10 >= 5) {
            x = 102 - x;
          }
          vertices_x[vertex] = x;
          vertices_y[vertex] = y;
          vertex = vertex + 1;
        }
        var row = 0;
        while (row < 64) {
          var col = 0;
          while (col < 64) {
            coverage[col] = 0;
            col = col + 1;
          }
          var subpixel = 0;
          while (subpixel < 2) {
            var position = 2 * row + subpixel;
            var n = 0;
            vertex = 0;
            while (vertex < 20) {
              var next_vertex = vertex + 1;
              if (vertex % 10 == 9) {
                next_vertex = vertex - 9;
              }
              var low = vertex;
              var high = next_vertex;
              if (vertices_y[low] > vertices_y[high]) {
                low = next_vertex;
                high = vertex;
              }
              var y_low = vertices_y[low];
              var y_high = vertices_y[high];
              if (position >= y_low && position < y_high) {
                var x_low = vertices_x[low];
                var x_high = vertices_x[high];
                var dy = y_high - y_low;
                var numerator = x_low * (y_high - position) + x_high * (position - y_low);
                var crossing = numerator / dy;
                var slot = n;
                var moving = 1;
                while (slot > 0 && moving > 0) {
                  if (crossings[slot - 1] > crossing) {
                    crossings[slot] = crossings[slot - 1];
                    slot = slot - 1;
                  } else {
                    moving = 0;
                  }
                }
                crossings[slot] = crossing;
                n = n + 1;
              }
              vertex = vertex + 1;
            }
            var pair_index = 0;
            while (pair_index + 1 < n) {
              var px = crossings[pair_index];
              var stop = crossings[pair_index + 1];
              while (px < stop) {
                col = px / 2;
                coverage[col] = coverage[col] + 1;
                px = px + 1;
              }
              pair_index = pair_index + 2;
            }
            subpixel = subpixel + 1;
          }
          col = 0;
          while (col < 64) {
            digest = mix(digest, coverage[col]);
            col = col + 1;
          }
          row = row + 1;
        }
        glyph = glyph + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
