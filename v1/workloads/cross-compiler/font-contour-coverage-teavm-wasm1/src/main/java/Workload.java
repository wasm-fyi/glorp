import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
  private static final int[] vertices_x = new int[20];
  private static final int[] vertices_y = new int[20];
  private static final int[] crossings = new int[20];
  private static final int[] coverage = new int[64];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int glyph = 0;
    while (glyph < 48) {
      int vertex = 0;
      while (vertex < 20) {
        int x = 18 + ((vertex * 37 + glyph * 17) % 29);
        int y = 8 + ((vertex * 73 + glyph * 23) % 112);
        if (vertex % 10 >= 5) {
          x = 102 - x;
        }
        vertices_x[vertex] = x;
        vertices_y[vertex] = y;
        vertex = vertex + 1;
      }
      int row = 0;
      while (row < 64) {
        int col = 0;
        while (col < 64) {
          coverage[col] = 0;
          col = col + 1;
        }
        int subpixel = 0;
        while (subpixel < 2) {
          int position = 2 * row + subpixel;
          int n = 0;
          vertex = 0;
          while (vertex < 20) {
            int next_vertex = vertex + 1;
            if (vertex % 10 == 9) {
              next_vertex = vertex - 9;
            }
            int low = vertex;
            int high = next_vertex;
            if (vertices_y[low] > vertices_y[high]) {
              low = next_vertex;
              high = vertex;
            }
            int y_low = vertices_y[low];
            int y_high = vertices_y[high];
            if (position >= y_low && position < y_high) {
              int x_low = vertices_x[low];
              int x_high = vertices_x[high];
              int dy = y_high - y_low;
              int numerator = x_low * (y_high - position) + x_high * (position - y_low);
              int crossing = numerator / dy;
              int slot = n;
              int moving = 1;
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
          int pair_index = 0;
          while (pair_index + 1 < n) {
            int px = crossings[pair_index];
            int stop = crossings[pair_index + 1];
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
}
