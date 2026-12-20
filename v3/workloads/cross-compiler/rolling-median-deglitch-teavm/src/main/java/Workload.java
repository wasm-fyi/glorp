import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Repairs short sensor impulses using two-level rolling histograms and median-centered deviation thresholds.
  private static final int[] window = new int[128];
  private static final int[] histogram = new int[256];
  private static final int[] buckets = new int[16];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int channel = 0;
    while (channel < 28) {
      int value = 0;
      while (value < 256) {
        histogram[value] = 0;
        value = value + 1;
      }
      int group = 0;
      while (group < 16) {
        buckets[group] = 0;
        group = group + 1;
      }
      int sample = 0;
      int corrected = 0;
      while (sample < 4096) {
        int center = 80 + ((sample / 17) * 19 + channel * 17) % 95;
        int reading = center + (sample * 97 + channel * 73) % 37 - 18;
        if ((sample * 53 + channel * 47 + (sample / 13) * 19) % 83 < 6) {
          reading = (sample * 97 + channel * 19) % 256;
        }
        int cursor = sample % 128;
        int count = sample + 1;
        if (sample >= 128) {
          int dropped = window[cursor];
          histogram[dropped] = histogram[dropped] - 1;
          group = dropped / 16;
          buckets[group] = buckets[group] - 1;
          count = 128;
        }
        window[cursor] = reading;
        histogram[reading] = histogram[reading] + 1;
        group = reading / 16;
        buckets[group] = buckets[group] + 1;
        int rank = (count + 1) / 2;
        group = 0;
        while (rank > buckets[group]) {
          rank = rank - buckets[group];
          group = group + 1;
        }
        int median = 16 * group;
        while (rank > histogram[median]) {
          rank = rank - histogram[median];
          median = median + 1;
        }
        int diff = reading - median;
        if (diff < 0) {
          diff = 0 - diff;
        }
        if (diff > 43 + channel % 11) {
          corrected = corrected + 1;
          reading = median;
        }
        digest = mix(digest, reading);
        sample = sample + 1;
      }
      digest = mix(digest, corrected);
      channel = channel + 1;
    }
    return digest;
  }
}
