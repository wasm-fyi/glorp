import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Extracts reversals from noisy strain gauge traces and applies four-point rainflow fatigue counting.
  private static final int[] extrema = new int[3072];
  private static final int[] cycle_histogram = new int[144];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int sensor = 0;
    while (sensor < 32) {
      int bucket = 0;
      while (bucket < 144) {
        cycle_histogram[bucket] = 0;
        bucket = bucket + 1;
      }
      int count = 0;
      int direction = 0;
      int prev = 0;
      int sample = 0;
      while (sample < 3072) {
        int phase = (sample * (3 + sensor % 5)) % 190;
        if (phase > 95) {
          phase = 190 - phase;
        }
        int reading = 768 + phase * (5 + (sample / 317) % 5) + (sample * 19 + sensor * 71) % 143;
        int following = 0;
        if (reading > prev) {
          following = 1;
        } else if (reading < prev) {
          following = 2;
        }
        int reversal = 0;
        if (sample == 0) {
          reversal = 1;
          following = 0;
          prev = reading;
        } else if (direction != 0 && following != 0 && direction != following) {
          reversal = 1;
        }
        if (reversal > 0) {
          extrema[count] = prev;
          count = count + 1;
          int more = 1;
          while (count >= 4 && more > 0) {
            int left = extrema[count - 3] - extrema[count - 4];
            int middle = extrema[count - 2] - extrema[count - 3];
            int right = extrema[count - 1] - extrema[count - 2];
            if (left < 0) {
              left = 0 - left;
            }
            if (middle < 0) {
              middle = 0 - middle;
            }
            if (right < 0) {
              right = 0 - right;
            }
            if (middle <= left && middle <= right) {
              bucket = middle / 8;
              cycle_histogram[bucket] = cycle_histogram[bucket] + 2;
              extrema[count - 3] = extrema[count - 1];
              count = count - 2;
            } else {
              more = 0;
            }
          }
        }
        if (following > 0) {
          direction = following;
        }
        prev = reading;
        sample = sample + 1;
      }
      if (prev != extrema[count - 1]) {
        extrema[count] = prev;
        count = count + 1;
      }
      int i = 1;
      while (i < count) {
        int partial = extrema[i] - extrema[i - 1];
        if (partial < 0) {
          partial = 0 - partial;
        }
        bucket = partial / 8;
        cycle_histogram[bucket] = cycle_histogram[bucket] + 1;
        i = i + 1;
      }
      bucket = 0;
      while (bucket < 144) {
        digest = mix(digest, cycle_histogram[bucket]);
        bucket = bucket + 1;
      }
      sensor = sensor + 1;
    }
    return digest;
  }
}
