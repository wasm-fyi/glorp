import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Builds warehouse picking tours using nearest-neighbor seeding and bounded first-improvement two-opt.
  private static final int[] coordinates_x = new int[88];
  private static final int[] coordinates_y = new int[88];
  private static final int[] distance_map = new int[7744];
  private static final int[] order_ids = new int[88];
  private static final int[] picked = new int[88];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int wave = 0;
    while (wave < 18) {
      int item = 0;
      while (item < 88) {
        coordinates_x[item] = (item * 31 + (item / 9) * 71 + wave * 17) % 171;
        coordinates_y[item] = (item * 19 + (item / 11) * 97 + wave * 31) % 147;
        picked[item] = 0;
        item = item + 1;
      }
      item = 0;
      while (item < 88) {
        int other = 0;
        while (other < 88) {
          int dx = coordinates_x[item] - coordinates_x[other];
          int dy = coordinates_y[item] - coordinates_y[other];
          if (dx < 0) {
            dx = 0 - dx;
          }
          if (dy < 0) {
            dy = 0 - dy;
          }
          distance_map[item * 88 + other] = dx + dy;
          other = other + 1;
        }
        item = item + 1;
      }
      int current = 0;
      order_ids[0] = current;
      picked[current] = 1;
      int pos = 1;
      while (pos < 88) {
        int selected = 0;
        int best = 1000;
        item = 0;
        while (item < 88) {
          int distance = distance_map[current * 88 + item];
          if (picked[item] == 0 && distance < best) {
            selected = item;
            best = distance;
          }
          item = item + 1;
        }
        order_ids[pos] = selected;
        picked[selected] = 1;
        current = selected;
        pos = pos + 1;
      }
      int iteration = 0;
      int improving = 1;
      while (iteration < 64 && improving > 0) {
        improving = 0;
        int left = 0;
        while (left < 86 && improving == 0) {
          int a = order_ids[left];
          int b = order_ids[left + 1];
          int right = left + 2;
          while (right < 88 && improving == 0) {
            int c = order_ids[right];
            int d = order_ids[(right + 1) % 88];
            int old_cost = distance_map[a * 88 + b] + distance_map[c * 88 + d];
            int new_cost = distance_map[a * 88 + c] + distance_map[b * 88 + d];
            if (new_cost < old_cost) {
              int lo = left + 1;
              int hi = right;
              while (lo < hi) {
                int swap = order_ids[lo];
                order_ids[lo] = order_ids[hi];
                order_ids[hi] = swap;
                lo = lo + 1;
                hi = hi - 1;
              }
              improving = 1;
            }
            right = right + 1;
          }
          left = left + 1;
        }
        iteration = iteration + 1;
      }
      pos = 0;
      int total = 0;
      while (pos < 88) {
        int a = order_ids[pos];
        int b = order_ids[(pos + 1) % 88];
        total = total + distance_map[a * 88 + b];
        digest = mix(digest, a);
        pos = pos + 1;
      }
      digest = mix(digest, total);
      wave = wave + 1;
    }
    return digest;
  }
}
