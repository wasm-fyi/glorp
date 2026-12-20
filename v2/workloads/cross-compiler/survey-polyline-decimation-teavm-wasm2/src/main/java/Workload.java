import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Simplifies dense survey tracks by recursive splitting with an L1-scaled point-to-line error bound.
  private static final int[] coordinates_y = new int[512];
  private static final int[] selected = new int[512];
  private static final int[] stack_left = new int[512];
  private static final int[] stack_right = new int[512];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int survey = 0;
    while (survey < 42) {
      int point = 0;
      while (point < 512) {
        int phase = (point * (3 + survey % 5)) % 190;
        if (phase >= 95) {
          phase = 190 - phase;
        }
        coordinates_y[point] = phase * (2 + (point / 113) % 3) + (point * 19 + survey * 23) % 27;
        selected[point] = 0;
        point = point + 1;
      }
      selected[0] = 1;
      selected[511] = 1;
      stack_left[0] = 0;
      stack_right[0] = 511;
      int depth = 1;
      int tolerance = 4 + survey % 14;
      while (depth > 0) {
        depth = depth - 1;
        int left = stack_left[depth];
        int right = stack_right[depth];
        int dy = coordinates_y[right] - coordinates_y[left];
        int dx = right - left;
        int scale = dx + dy;
        if (dy < 0) {
          scale = dx - dy;
        }
        int furthest = 0;
        int error_value = scale * tolerance;
        point = left + 1;
        while (point < right) {
          int vertical = coordinates_y[point] - coordinates_y[left];
          int cross = vertical * dx - (point - left) * dy;
          if (cross < 0) {
            cross = 0 - cross;
          }
          if (cross > error_value) {
            error_value = cross;
            furthest = point;
          }
          point = point + 1;
        }
        if (furthest > 0) {
          selected[furthest] = 1;
          stack_left[depth] = left;
          stack_right[depth] = furthest;
          stack_left[depth + 1] = furthest;
          stack_right[depth + 1] = right;
          depth = depth + 2;
        }
      }
      point = 0;
      while (point < 512) {
        if (selected[point] == 1) {
          digest = mix(digest, point);
          digest = mix(digest, coordinates_y[point]);
        }
        point = point + 1;
      }
      survey = survey + 1;
    }
    return digest;
  }
}
