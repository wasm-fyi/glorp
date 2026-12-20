import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Estimates camera translation from sparse feature correspondences with bounded-consensus scoring and a robust refinement.
  private static final int[] delta_x = new int[288];
  private static final int[] delta_y = new int[288];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int frame = 0;
    while (frame < 34) {
      int original_x = (frame * 17 + 41) % 73 - 36;
      int original_y = (frame * 19 + 71) % 85 - 42;
      int i = 0;
      while (i < 288) {
        int nx = (i * 37 + frame * 31 + (i / 17) * 19) % 11 - 5;
        int ny = (i * 47 + frame * 43 + (i / 19) * 31) % 13 - 6;
        if ((i * 71 + frame * 13) % 97 < 27) {
          nx = (i * 71 + frame * 13) % 119 - 59;
          ny = (i * 37 + frame * 73) % 139 - 69;
        }
        delta_x[i] = original_x + nx;
        delta_y[i] = original_y + ny;
        i = i + 1;
      }
      int trial = 0;
      int inlier_best = 0;
      int cost_best = 10000000;
      int pick_x = 0;
      int pick_y = 0;
      while (trial < 80) {
        int candidate = (trial * 71 + frame * 31) % 288;
        int x = delta_x[candidate];
        int y = delta_y[candidate];
        int count = 0;
        int cost = 0;
        i = 0;
        while (i < 288) {
          int dx = delta_x[i] - x;
          int dy = delta_y[i] - y;
          int error_value = dx * dx + dy * dy;
          if (error_value <= 113) {
            count = count + 1;
            cost = cost + error_value;
          }
          i = i + 1;
        }
        if (count > inlier_best || (count == inlier_best && cost < cost_best)) {
          inlier_best = count;
          cost_best = cost;
          pick_x = x;
          pick_y = y;
        }
        trial = trial + 1;
      }
      int sum_x = 0;
      int sum_y = 0;
      i = 0;
      while (i < 288) {
        int x = delta_x[i];
        int y = delta_y[i];
        int dx = x - pick_x;
        int dy = y - pick_y;
        if (dx * dx + dy * dy <= 113) {
          sum_x = sum_x + x;
          sum_y = sum_y + y;
        }
        i = i + 1;
      }
      int center_x = sum_x / inlier_best;
      int center_y = sum_y / inlier_best;
      digest = mix(digest, center_x + 1024);
      digest = mix(digest, center_y + 1024);
      digest = mix(digest, inlier_best);
      digest = mix(digest, cost_best);
      frame = frame + 1;
    }
    return digest;
  }
}
