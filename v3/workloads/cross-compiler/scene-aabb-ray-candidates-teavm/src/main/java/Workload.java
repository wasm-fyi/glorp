import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Builds a static bounding-volume tree and enumerates candidate occluders for fixed-point visibility rays.
  private static final int[] min_x = new int[512];
  private static final int[] max_x = new int[512];
  private static final int[] min_y = new int[512];
  private static final int[] max_y = new int[512];
  private static final int[] pending = new int[512];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int scene = 0;
    while (scene < 26) {
      int item = 0;
      while (item < 256) {
        int sector_x = (item / 16) % 4;
        int sector_y = (item / 64) % 4;
        int x = sector_x * 128 + (item * 97 + scene * 71) % 113;
        int y = sector_y * 128 + (item * 71 + scene * 97) % 113;
        min_x[256 + item] = x;
        min_y[256 + item] = y;
        max_x[256 + item] = x + 4 + (item * 43 + scene * 17) % 29;
        max_y[256 + item] = y + 4 + (item * 37 + scene * 23) % 25;
        item = item + 1;
      }
      int node_id = 255;
      while (node_id > 0) {
        int left = 2 * node_id;
        int right = left + 1;
        min_x[node_id] = min_x[left];
        min_y[node_id] = min_y[left];
        max_x[node_id] = max_x[left];
        max_y[node_id] = max_y[left];
        if (min_x[right] < min_x[node_id]) {
          min_x[node_id] = min_x[right];
        }
        if (min_y[right] < min_y[node_id]) {
          min_y[node_id] = min_y[right];
        }
        if (max_x[right] > max_x[node_id]) {
          max_x[node_id] = max_x[right];
        }
        if (max_y[right] > max_y[node_id]) {
          max_y[node_id] = max_y[right];
        }
        node_id = node_id - 1;
      }
      int ray_id = 0;
      while (ray_id < 320) {
        int x = (ray_id * 29 + scene * 47) % 99;
        int y = (ray_id * 31 + scene * 67 + (ray_id / 17) * 13) % 512;
        int slope = (ray_id * 53 + scene * 23) % 145 - 72;
        int hits = 0;
        int hit_ids = 0;
        pending[0] = 1;
        int depth = 1;
        while (depth > 0) {
          depth = depth - 1;
          node_id = pending[depth];
          int start_x = min_x[node_id];
          int stop_x = max_x[node_id];
          if (x > start_x) {
            start_x = x;
          }
          if (start_x <= stop_x) {
            int at_start = 64 * y + slope * (start_x - x);
            int at_stop = 64 * y + slope * (stop_x - x);
            int bottom = at_start;
            int top = at_stop;
            if (at_start > at_stop) {
              bottom = at_stop;
              top = at_start;
            }
            if (top >= 64 * min_y[node_id] && bottom <= 64 * max_y[node_id]) {
              if (node_id >= 256) {
                hits = hits + 1;
                hit_ids = hit_ids + node_id - 255;
              } else {
                pending[depth] = 2 * node_id + 1;
                pending[depth + 1] = 2 * node_id;
                depth = depth + 2;
              }
            }
          }
        }
        digest = mix(digest, hits);
        digest = mix(digest, hit_ids);
        ray_id = ray_id + 1;
      }
      scene = scene + 1;
    }
    return digest;
  }
}
