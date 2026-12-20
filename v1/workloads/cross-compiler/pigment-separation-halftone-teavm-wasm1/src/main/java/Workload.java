import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Applies serpentine quantization and diffuses neighboring pigment errors across coarse scanned graphics.
  private static final int[] current_error = new int[100];
  private static final int[] next_error = new int[100];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int plate = 0;
    while (plate < 16) {
      int pad = 0;
      while (pad < 100) {
        current_error[pad] = 0;
        pad = pad + 1;
      }
      int row = 0;
      while (row < 86) {
        pad = 0;
        while (pad < 100) {
          next_error[pad] = 0;
          pad = pad + 1;
        }
        int x = 0;
        int direction = 1;
        if (row % 2 == 1) {
          direction = -1;
        }
        int density = 0;
        while (x < 96) {
          int col = x + 2;
          if (direction < 0) {
            col = 97 - x;
          }
          int target = 172 + (103 * col + 131 * row + 97 * plate + col * row) % 682;
          int corrected = target + current_error[col] / 16;
          int dot_level = 0;
          if (corrected > 500) {
            dot_level = 1000;
            density = density + 1 + col % 7;
          }
          int error_value = corrected - dot_level;
          current_error[col + direction] = current_error[col + direction] + 7 * error_value;
          next_error[col - direction] = next_error[col - direction] + 3 * error_value;
          next_error[col] = next_error[col] + 5 * error_value;
          next_error[col + direction] = next_error[col + direction] + error_value;
          x = x + 1;
        }
        pad = 0;
        while (pad < 100) {
          current_error[pad] = next_error[pad];
          pad = pad + 1;
        }
        digest = mix(digest, density);
        row = row + 1;
      }
      plate = plate + 1;
    }
    return digest;
  }
}
