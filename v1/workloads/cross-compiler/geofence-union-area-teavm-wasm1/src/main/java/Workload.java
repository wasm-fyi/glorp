import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Sweeps geofence rectangles to compute union area and boundary length over a raster coordinate domain.
  private static final int[] change_head = new int[257];
  private static final int[] event_next = new int[1025];
  private static final int[] event_lower = new int[1025];
  private static final int[] event_upper = new int[1025];
  private static final int[] coverage_units = new int[192];
  private static final int[] previous_mask = new int[192];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int zone = 0;
    while (zone < 30) {
      int x = 0;
      while (x <= 256) {
        change_head[x] = 0;
        x = x + 1;
      }
      int y = 0;
      while (y < 192) {
        coverage_units[y] = 0;
        previous_mask[y] = 0;
        y = y + 1;
      }
      int item = 0;
      while (item < 512) {
        int left = (item * 73 + (item / 17) * 47 + zone * 37) % 256;
        int lower = (item * 31 + (item / 19) * 13 + zone * 71) % 192;
        int right = left + 1 + (item * 19 + zone * 17) % 27;
        int upper = lower + 1 + (item * 83 + zone * 41) % 19;
        if (right > 256) {
          right = 256;
        }
        if (upper > 192) {
          upper = 192;
        }
        int opening = item * 2 + 1;
        int closing = opening + 1;
        event_next[opening] = change_head[left];
        event_lower[opening] = lower;
        event_upper[opening] = upper;
        change_head[left] = opening;
        event_next[closing] = change_head[right];
        event_lower[closing] = lower;
        event_upper[closing] = upper;
        change_head[right] = closing;
        item = item + 1;
      }
      int area = 0;
      int perimeter = 0;
      x = 0;
      while (x <= 256) {
        int event_id = change_head[x];
        while (event_id > 0) {
          y = event_lower[event_id];
          int upper = event_upper[event_id];
          int direction = 1;
          if (event_id % 2 == 0) {
            direction = -1;
          }
          while (y < upper) {
            coverage_units[y] = coverage_units[y] + direction;
            y = y + 1;
          }
          event_id = event_next[event_id];
        }
        y = 0;
        int below = 0;
        while (y < 192) {
          int state = 0;
          if (coverage_units[y] > 0) {
            state = 1;
          }
          if (state != below) {
            perimeter = perimeter + 1;
          }
          if (state != previous_mask[y]) {
            perimeter = perimeter + 1;
          }
          previous_mask[y] = state;
          below = state;
          area = area + state;
          y = y + 1;
        }
        perimeter = perimeter + below;
        x = x + 1;
      }
      digest = mix(digest, area);
      digest = mix(digest, perimeter);
      zone = zone + 1;
    }
    return digest;
  }
}
