import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Compresses bounded sensor residuals with block-adaptive Rice coding and verifies decoded samples.
  private static final int[] readings = new int[1536];
  private static final int[] residuals = new int[1536];
  private static final int[] packet = new int[32768];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int record_id = 0;
    while (record_id < 24) {
      int offset = 0;
      int previous = 1024;
      int i = 0;
      while (i < 1536) {
        int sample = 960 + (i / 48) * 7 + (i % 48) * (1 + (record_id + i / 193) % 5);
        sample = sample + (i * 11 + record_id * 31) % (3 + (i / 128) % 17);
        int delta = sample - previous;
        int code = 2 * delta;
        if (delta < 0) {
          code = 0 - 2 * delta - 1;
        }
        readings[i] = sample;
        residuals[i] = code;
        previous = sample;
        i = i + 1;
      }
      int base = 0;
      while (base < 1536) {
        int sum = 0;
        i = base;
        while (i < base + 48) {
          sum = sum + residuals[i];
          i = i + 1;
        }
        int divisor = 1;
        while (divisor * 96 < sum) {
          divisor = divisor * 2;
        }
        packet[offset] = divisor;
        offset = offset + 1;
        i = base;
        while (i < base + 48) {
          int code = residuals[i];
          int prefix = code / divisor;
          while (prefix > 0) {
            packet[offset] = 0;
            offset = offset + 1;
            prefix = prefix - 1;
          }
          packet[offset] = 1;
          offset = offset + 1;
          int remain = code % divisor;
          int weight = 1;
          while (weight < divisor) {
            packet[offset] = (remain / weight) % 2;
            offset = offset + 1;
            weight = weight * 2;
          }
          i = i + 1;
        }
        base = base + 48;
      }
      digest = mix(digest, offset);
      previous = 1024;
      offset = 0;
      base = 0;
      while (base < 1536) {
        int divisor = packet[offset];
        offset = offset + 1;
        i = base;
        while (i < base + 48) {
          int code = 0;
          while (packet[offset] == 0) {
            code = code + divisor;
            offset = offset + 1;
          }
          offset = offset + 1;
          int weight = 1;
          while (weight < divisor) {
            code = code + weight * packet[offset];
            offset = offset + 1;
            weight = weight * 2;
          }
          int delta = code / 2;
          if (code % 2 > 0) {
            delta = 0 - delta - 1;
          }
          previous = previous + delta;
          digest = mix(digest, previous + readings[i]);
          i = i + 1;
        }
        base = base + 48;
      }
      record_id = record_id + 1;
    }
    return digest;
  }
}
