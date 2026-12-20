import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Removes six minimum-energy vertical seams from each of eight grayscale panoramas.
  private static final int[] pixels = new int[5120];
  private static final int[] costs = new int[5120];
  private static final int[] parents = new int[5120];
  private static final int[] seam = new int[64];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int frame = 0;
    while (frame < 8) {
      int y = 0;
      while (y < 64) {
        int x = 0;
        while (x < 80) {
          pixels[y * 80 + x] = (x * x + y * 31 + x * y * 3 + (x / 11) * (y / 9) * 17 + frame * (101 + x)) % 256;
          x = x + 1;
        }
        y = y + 1;
      }
      int width = 80;
      while (width > 74) {
        y = 0;
        while (y < 64) {
          int x = 0;
          while (x < width) {
            int p = y * 80 + x;
            int l = p;
            int r = p;
            int u = p;
            int d = p;
            if (x > 0) {
              l = p - 1;
            }
            if (x + 1 < width) {
              r = p + 1;
            }
            if (y > 0) {
              u = p - 80;
            }
            if (y < 63) {
              d = p + 80;
            }
            int gx = pixels[r] - pixels[l];
            int gy = pixels[d] - pixels[u];
            int energy = gx * gx + gy * gy;
            int parent = x;
            if (y > 0) {
              if (x > 0) {
                parent = x - 1;
              }
              if (costs[u] < costs[y * 80 - 80 + parent]) {
                parent = x;
              }
              if (x + 1 < width) {
                if (costs[u + 1] < costs[y * 80 - 80 + parent]) {
                  parent = x + 1;
                }
              }
              energy = energy + costs[y * 80 - 80 + parent];
            }
            costs[p] = energy;
            parents[p] = parent;
            x = x + 1;
          }
          y = y + 1;
        }
        int best = 0;
        int candidate = 1;
        while (candidate < width) {
          if (costs[5040 + candidate] < costs[5040 + best]) {
            best = candidate;
          }
          candidate = candidate + 1;
        }
        digest = mix(digest, costs[5040 + best] % 16777213);
        y = 64;
        while (y > 0) {
          y = y - 1;
          seam[y] = best;
          best = parents[y * 80 + best];
        }
        y = 0;
        while (y < 64) {
          int x = seam[y];
          digest = mix(digest, x);
          while (x + 1 < width) {
            pixels[y * 80 + x] = pixels[y * 80 + x + 1];
            x = x + 1;
          }
          y = y + 1;
        }
        width = width - 1;
      }
      y = 0;
      while (y < 64) {
        int x = 0;
        while (x < width) {
          digest = mix(digest, pixels[y * 80 + x]);
          x = x + 1;
        }
        y = y + 1;
      }
      frame = frame + 1;
    }
    return digest;
  }
}
