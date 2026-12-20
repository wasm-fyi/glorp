import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Fits rolling fixed-point sensor calibration lines, predicting each incoming sample before updating the window.
  private static final int[] past_input = new int[89];
  private static final int[] past_output = new int[89];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int channel = 0;
    while (channel < 32) {
      int n = 0;
      int slot = 0;
      int sx = 0;
      int sy = 0;
      int sxx = 0;
      int sxy = 0;
      int t = 0;
      while (t < 8192) {
        int input_value = (t * 37 + channel * 13 + (t / 41) * 17) % 128;
        int response = 160 + input_value * (4 + (t / 641 + channel) % 5) + (t * 113 + channel * 31) % 61;
        if (n > 4) {
          int variance = n * sxx - sx * sx;
          int covariance = n * sxy - sx * sy;
          int slope = 0;
          if (variance > 0) {
            slope = (4 * covariance) / variance;
          }
          int center = sy / n;
          int origin = sx / n;
          int forecast = center + (slope * (input_value - origin)) / 4;
          int deviation = response - forecast;
          if (deviation < 0) {
            deviation = 0 - deviation;
          }
          digest = mix(digest, deviation * 31 + 4 * forecast + 8192);
        }
        if (n == 89) {
          int old_x = past_input[slot];
          int old_y = past_output[slot];
          sx = sx - old_x;
          sy = sy - old_y;
          sxx = sxx - old_x * old_x;
          sxy = sxy - old_x * old_y;
        } else {
          n = n + 1;
        }
        past_input[slot] = input_value;
        past_output[slot] = response;
        sx = sx + input_value;
        sy = sy + response;
        sxx = sxx + input_value * input_value;
        sxy = sxy + input_value * response;
        slot = (slot + 1) % 89;
        t = t + 1;
      }
      channel = channel + 1;
    }
    return digest;
  }
}
