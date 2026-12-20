import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Decodes multiplexed instrument channels and ranks dominant Walsh coefficients over synchronized sample blocks.
  private static final int[] sample_block = new int[256];
  private static final int[] power = new int[256];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int instrument = 0;
    while (instrument < 32) {
      int bin = 0;
      while (bin < 256) {
        power[bin] = 0;
        bin = bin + 1;
      }
      int frame = 0;
      while (frame < 24) {
        int sample = 0;
        while (sample < 256) {
          int carriers = 0;
          int lane = 1;
          while (lane <= 8) {
            int speaker = (instrument * 37 + frame * 11 + lane * 53) % 256;
            int code_sign = 1;
            int address = sample;
            while (address > 0 && speaker > 0) {
              if (address % 2 == 1 && speaker % 2 == 1) {
                code_sign = 0 - code_sign;
              }
              address = address / 2;
              speaker = speaker / 2;
            }
            carriers = carriers + code_sign * (13 + lane * lane + frame % 7);
            lane = lane + 1;
          }
          sample_block[sample] = carriers + (sample * 31 + instrument * 13 + frame * 17) % 61 - 30;
          sample = sample + 1;
        }
        int stride = 1;
        while (stride < 256) {
          int group = 0;
          while (group < 256) {
            int item = 0;
            while (item < stride) {
              int left = group + item;
              int right = left + stride;
              int a = sample_block[left];
              int b = sample_block[right];
              sample_block[left] = a + b;
              sample_block[right] = a - b;
              item = item + 1;
            }
            group = group + stride * 2;
          }
          stride = stride * 2;
        }
        bin = 0;
        while (bin < 256) {
          int coefficient = sample_block[bin];
          if (coefficient < 0) {
            coefficient = 0 - coefficient;
          }
          power[bin] = power[bin] + coefficient;
          bin = bin + 1;
        }
        frame = frame + 1;
      }
      int place = 0;
      while (place < 12) {
        int best = 0;
        bin = 1;
        while (bin < 256) {
          if (power[bin] > power[best]) {
            best = bin;
          }
          bin = bin + 1;
        }
        digest = mix(digest, best);
        digest = mix(digest, power[best]);
        power[best] = 0;
        place = place + 1;
      }
      instrument = instrument + 1;
    }
    return digest;
  }
}
