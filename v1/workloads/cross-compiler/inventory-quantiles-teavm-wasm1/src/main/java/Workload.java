import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Uses a Fenwick histogram to track stock price percentiles during alternating batched restocks and markdowns.
  private static final int[] bin_counts = new int[1025];
  private static final int[] inventory = new int[3072];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int region = 0;
    while (region < 14) {
      int pos = 0;
      while (pos < 1025) {
        bin_counts[pos] = 0;
        pos = pos + 1;
      }
      int item = 0;
      while (item < 3072) {
        int price = 1 + (item * 23 + (item / 11) * 69 + region * 7) % 1024;
        inventory[item] = price;
        pos = price;
        while (pos <= 1024) {
          bin_counts[pos] = bin_counts[pos] + 1;
          int step = 1;
          while ((pos / step) % 2 == 0) {
            step = step * 2;
          }
          pos = pos + step;
        }
        item = item + 1;
      }
      int order = 0;
      while (order < 3072) {
        item = (order * 19 + region * 7) % 3072;
        int old_price = inventory[item];
        int new_price = 1 + (old_price * 5 + (order % 17) * 39 + region) % 1024;
        inventory[item] = new_price;
        pos = old_price;
        while (pos <= 1024) {
          bin_counts[pos] = bin_counts[pos] - 1;
          int step = 1;
          while ((pos / step) % 2 == 0) {
            step = step * 2;
          }
          pos = pos + step;
        }
        pos = new_price;
        while (pos <= 1024) {
          bin_counts[pos] = bin_counts[pos] + 1;
          int step = 1;
          while ((pos / step) % 2 == 0) {
            step = step * 2;
          }
          pos = pos + step;
        }
        if (order % 13 == 0) {
          int target = 1 + (order * 179 + region * 7) % 3072;
          int jump = 1024;
          pos = 0;
          while (jump > 0) {
            int candidate = pos + jump;
            if (candidate <= 1024) {
              if (bin_counts[candidate] < target) {
                target = target - bin_counts[candidate];
                pos = candidate;
              }
            }
            jump = jump / 2;
          }
          digest = mix(digest, pos + 1);
        }
        order = order + 1;
      }
      region = region + 1;
    }
    return digest;
  }
}
