import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Maintains segment-tree minima and maxima for streaming sensor corrections and interval alarm queries.
  private static final int[] floor_tree = new int[4096];
  private static final int[] ceil_tree = new int[4096];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int station = 0;
    while (station < 28) {
      int pos = 0;
      while (pos < 2048) {
        int value = (pos * 113 + (pos / 31) * 73 + station * 19) % 2048;
        floor_tree[pos + 2048] = value;
        ceil_tree[pos + 2048] = value;
        pos = pos + 1;
      }
      pos = 2047;
      while (pos > 0) {
        int lo = floor_tree[2 * pos];
        int hi = ceil_tree[2 * pos];
        if (floor_tree[2 * pos + 1] < lo) {
          lo = floor_tree[2 * pos + 1];
        }
        if (ceil_tree[2 * pos + 1] > hi) {
          hi = ceil_tree[2 * pos + 1];
        }
        floor_tree[pos] = lo;
        ceil_tree[pos] = hi;
        pos = pos - 1;
      }
      int operation = 0;
      while (operation < 4096) {
        if (operation % 3 == 0) {
          pos = 2048 + (operation * 73 + station * 19) % 2048;
          int value = (operation * 29 + station * 131 + (operation / 13) * 337) % 2048;
          floor_tree[pos] = value;
          ceil_tree[pos] = value;
          pos = pos / 2;
          while (pos > 0) {
            int lo = floor_tree[2 * pos];
            int hi = ceil_tree[2 * pos];
            if (floor_tree[2 * pos + 1] < lo) {
              lo = floor_tree[2 * pos + 1];
            }
            if (ceil_tree[2 * pos + 1] > hi) {
              hi = ceil_tree[2 * pos + 1];
            }
            floor_tree[pos] = lo;
            ceil_tree[pos] = hi;
            pos = pos / 2;
          }
        } else {
          int left = (operation * 79 + station * 89 + (operation / 17) * 189) % 1976;
          int right = left + 2 + (operation * 13 + station * 17) % 71;
          left = left + 2048;
          right = right + 2048;
          int low = 2048;
          int high = 0;
          while (left < right) {
            if (left % 2 == 1) {
              if (floor_tree[left] < low) {
                low = floor_tree[left];
              }
              if (ceil_tree[left] > high) {
                high = ceil_tree[left];
              }
              left = left + 1;
            }
            if (right % 2 == 1) {
              right = right - 1;
              if (floor_tree[right] < low) {
                low = floor_tree[right];
              }
              if (ceil_tree[right] > high) {
                high = ceil_tree[right];
              }
            }
            left = left / 2;
            right = right / 2;
          }
          digest = mix(digest, high);
          digest = mix(digest, low);
        }
        operation = operation + 1;
      }
      station = station + 1;
    }
    return digest;
  }
}
