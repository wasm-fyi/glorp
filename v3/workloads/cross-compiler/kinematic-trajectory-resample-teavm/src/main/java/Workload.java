import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Resamples irregular encoder readings using monotone cubic interpolation and tracks acceleration changes.
  private static final int[] timestamps = new int[192];
  private static final int[] positions = new int[192];
  private static final int[] tangent = new int[192];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int shaft = 0;
    while (shaft < 36) {
      int tick = 0;
      int value = 2048;
      int point = 0;
      while (point < 192) {
        tick = tick + 4 + (point * 41 + shaft * 29 + (point / 17) * 11) % 17;
        int speed = (point * 17 + shaft * 31 + (point / 23) * 7) % 71 - 30;
        value = value + speed;
        timestamps[point] = tick;
        positions[point] = value;
        tangent[point] = 0;
        point = point + 1;
      }
      point = 1;
      while (point < 191) {
        int left = positions[point] - positions[point - 1];
        int right = positions[point + 1] - positions[point];
        if (left * right > 0) {
          int dtl = timestamps[point] - timestamps[point - 1];
          int dtr = timestamps[point + 1] - timestamps[point];
          tangent[point] = (left + right) * 64 / (dtl + dtr);
          int low = left * 64 / dtl;
          int high = right * 64 / dtr;
          if (low < 0) {
            low = 0 - low;
          }
          if (high < 0) {
            high = 0 - high;
          }
          if (high < low) {
            low = high;
          }
          if (tangent[point] > 2 * low) {
            tangent[point] = 2 * low;
          }
          if (tangent[point] < 0 - 2 * low) {
            tangent[point] = 0 - 2 * low;
          }
        }
        point = point + 1;
      }
      int span = 0;
      int filtered = positions[0];
      int previous = positions[0];
      int last_slope = 0;
      tick = timestamps[0];
      while (tick < timestamps[191]) {
        while (timestamps[span + 1] <= tick) {
          span = span + 1;
        }
        int interval = timestamps[span + 1] - timestamps[span];
        int offset = (tick - timestamps[span]) * 64 / interval;
        int t2 = offset * offset / 64;
        int t3 = t2 * offset / 64;
        int a = 2 * t3 - 3 * t2 + 64;
        int b = t3 - 2 * t2 + offset;
        int c = 3 * t2 - 2 * t3;
        int d = t3 - t2;
        int left_slope = tangent[span] * interval / 64;
        int right_slope = tangent[span + 1] * interval / 64;
        value = (a * positions[span] + b * left_slope + c * positions[span + 1] + d * right_slope) / 64;
        filtered = (3 * filtered + value) / 4;
        int slope = filtered - previous;
        int acceleration = slope - last_slope;
        digest = mix(digest, 8192 + filtered * 2 + acceleration);
        previous = filtered;
        last_slope = slope;
        tick = tick + 3;
      }
      shaft = shaft + 1;
    }
    return digest;
  }
}
