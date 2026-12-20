// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Rasterizes deterministic polygonal glyph outlines with scanline edge intersections and even-odd supersampling.
static int vertices_x[20];
static int vertices_y[20];
static int crossings[20];
static int coverage[64];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(coverage, 0, sizeof(coverage));
}

int benchmark(void) {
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
      reset_working_set();
      int col = 64;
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
