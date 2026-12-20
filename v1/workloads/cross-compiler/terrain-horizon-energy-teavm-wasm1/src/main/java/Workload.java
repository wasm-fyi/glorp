import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Computes directional terrain shadows and direct solar exposure from integer horizon envelopes.
  private static final int[] ground = new int[3072];
  private static final int[] exposed = new int[3072];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int latitude = 0;
    while (latitude < 24) {
      int pos = 0;
      while (pos < 3072) {
        int x = pos % 64;
        int y = pos / 64;
        ground[pos] = 45 + ((x / 5) * (y / 7) * 19 + latitude * 53) % 173 + (x * 31 + y * 13 + latitude * 37) % 57;
        exposed[pos] = 0;
        pos = pos + 1;
      }
      int direction = 0;
      while (direction < 4) {
        int slope = 3 + (direction * 13 + latitude * 19) % 27;
        int lines = 48;
        int steps = 64;
        if (direction > 1) {
          lines = 64;
          steps = 48;
        }
        int line_id = 0;
        while (line_id < lines) {
          int step_id = 0;
          int skyline = 0;
          while (step_id < steps) {
            pos = line_id * 64 + step_id;
            if (direction == 1) {
              pos = line_id * 64 + 63 - step_id;
            } else if (direction == 2) {
              pos = 64 * step_id + line_id;
            } else if (direction == 3) {
              pos = 64 * (47 - step_id) + line_id;
            }
            int projection = ground[pos] * 16 + slope * step_id;
            if (projection >= skyline) {
              exposed[pos] = exposed[pos] + 20 + slope;
              skyline = projection;
            }
            step_id = step_id + 1;
          }
          line_id = line_id + 1;
        }
        direction = direction + 1;
      }
      pos = 0;
      while (pos < 3072) {
        digest = mix(digest, exposed[pos]);
        pos = pos + 1;
      }
      latitude = latitude + 1;
    }
    return digest;
  }
}
