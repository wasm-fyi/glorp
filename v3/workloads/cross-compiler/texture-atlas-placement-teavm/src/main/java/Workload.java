import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Packs sprite rectangles into texture pages by skyline search with rotation and contact-based tie-breaking.
  private static final int[] columns = new int[384];
  private static final int[] bounds = new int[4];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int atlas = 0;
    while (atlas < 12) {
      int x = 0;
      while (x < 384) {
        columns[x] = 0;
        x = x + 1;
      }
      int page = 0;
      while (page < 4) {
        bounds[page] = 0;
        page = page + 1;
      }
      int sprite = 0;
      while (sprite < 120) {
        int natural_w = 5 + (sprite * 71 + (sprite / 9) * 19 + atlas * 31) % 29;
        int natural_h = 4 + (sprite * 31 + (sprite / 11) * 47 + atlas * 17) % 31;
        int winner_page = 4;
        int winner_x = 0;
        int winner_y = 0;
        int winner_w = 0;
        int winner_h = 0;
        int best = 999999;
        int contact = 999999;
        page = 0;
        while (page < 4) {
          int rotate = 0;
          while (rotate < 2) {
            int width = natural_w;
            int height = natural_h;
            if (rotate == 1) {
              width = natural_h;
              height = natural_w;
            }
            x = 0;
            while (x + width <= 96) {
              int base = page * 96 + x;
              int y = 0;
              int sum = 0;
              int col = 0;
              while (col < width) {
                int level = columns[base + col];
                if (level > y) {
                  y = level;
                }
                sum = sum + level;
                col = col + 1;
              }
              int top = y + height;
              int gap = width * y - sum;
              if (top <= 384 && (top < best || (top == best && gap < contact))) {
                best = top;
                contact = gap;
                winner_page = page;
                winner_x = x;
                winner_y = y;
                winner_w = width;
                winner_h = height;
              }
              x = x + 4;
            }
            rotate = rotate + 1;
          }
          page = page + 1;
        }
        digest = mix(digest, winner_page);
        if (winner_page < 4) {
          digest = mix(digest, winner_x);
          digest = mix(digest, winner_y);
          digest = mix(digest, winner_w * 64 + winner_h);
          int col = 0;
          while (col < winner_w) {
            columns[winner_page * 96 + winner_x + col] = best;
            col = col + 1;
          }
          if (best > bounds[winner_page]) {
            bounds[winner_page] = best;
          }
        }
        sprite = sprite + 1;
      }
      page = 0;
      while (page < 4) {
        digest = mix(digest, bounds[page]);
        page = page + 1;
      }
      atlas = atlas + 1;
    }
    return digest;
  }
}
