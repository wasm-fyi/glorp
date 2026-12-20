import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Searches displaced block candidates with a sum-of-absolute-differences cost and motion tie-breaking.
  private static final int[] first_frame = new int[3072];
  private static final int[] second_frame = new int[3072];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int pair_id = 0;
    while (pair_id < 18) {
      int sample = 0;
      while (sample < 3072) {
        int y = sample / 64;
        int x = sample % 64;
        first_frame[sample] = (x * 97 + y * 131 + (x / 9) * (y / 7) * 43 + pair_id * 19) % 256;
        sample = sample + 1;
      }
      sample = 0;
      while (sample < 3072) {
        int y = sample / 64;
        int x = sample % 64;
        int sx = (x + 64 + (x / 21) * 2 - pair_id % 5 - 1) % 64;
        int sy = (y + 48 + (y / 17) * 3 - pair_id % 7 - 1) % 48;
        second_frame[sample] = (first_frame[sy * 64 + sx] + (sample * 17 + pair_id * 19) % 7) % 256;
        sample = sample + 1;
      }
      int y = 4;
      while (y < 36) {
        int x = 4;
        while (x < 52) {
          int vertical = 0;
          int winner = 100000;
          int mv = 0;
          while (vertical < 9) {
            int horizontal = 0;
            while (horizontal < 9) {
              int fx = x + horizontal - 4;
              int fy = y + vertical - 4;
              int error_value = 0;
              int j = 0;
              while (j < 8) {
                int i = 0;
                while (i < 8) {
                  int diff = first_frame[(fy + j) * 64 + fx + i] - second_frame[(y + j) * 64 + x + i];
                  if (diff < 0) {
                    diff = 0 - diff;
                  }
                  error_value = error_value + diff;
                  i = i + 1;
                }
                j = j + 1;
              }
              int dx = horizontal - 4;
              int dy = vertical - 4;
              error_value = error_value * 17 + dx * dx + dy * dy;
              if (error_value < winner) {
                winner = error_value;
                mv = 9 * vertical + horizontal;
              }
              horizontal = horizontal + 1;
            }
            vertical = vertical + 1;
          }
          digest = mix(digest, mv);
          digest = mix(digest, winner);
          x = x + 8;
        }
        y = y + 8;
      }
      pair_id = pair_id + 1;
    }
    return digest;
  }
}
