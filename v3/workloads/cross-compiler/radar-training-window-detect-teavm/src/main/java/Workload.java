import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Scans phased-array range spectra with rolling guard-cell CFAR estimates and local peak consolidation.
  private static final int[] spectral = new int[576];
  private static final int[] prefix_sum = new int[577];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int sweep = 0;
    while (sweep < 32) {
      int beam = 0;
      while (beam < 70) {
        prefix_sum[0] = 0;
        int bucket = 0;
        while (bucket < 576) {
          int energy = 12 + (bucket * 131 + beam * 71 + (bucket / 17) * sweep * 13) % 83;
          int peak = (beam * 29 + sweep * 43) % 539 + 15;
          int offset = bucket - peak;
          if (offset < 0) {
            offset = 0 - offset;
          }
          if (offset < 8) {
            energy = energy + 340 - offset * 26;
          }
          if ((bucket * 19 + beam * 17 + sweep * 13) % 113 < 3) {
            energy = energy + 72;
          }
          spectral[bucket] = energy;
          prefix_sum[bucket + 1] = prefix_sum[bucket] + energy;
          bucket = bucket + 1;
        }
        bucket = 15;
        int in_cluster = 0;
        int cluster_peak = 0;
        int cluster_energy = 0;
        while (bucket < 561) {
          int window_sum = prefix_sum[bucket - 2] - prefix_sum[bucket - 15];
          window_sum = window_sum + prefix_sum[bucket + 16] - prefix_sum[bucket + 3];
          int energy = spectral[bucket];
          int signal_bin = 0;
          if (energy * 26 > window_sum * 3) {
            signal_bin = 1;
            if (in_cluster == 0 || energy > cluster_energy) {
              cluster_peak = bucket;
              cluster_energy = energy;
            }
            in_cluster = 1;
          }
          if (signal_bin == 0 && in_cluster == 1) {
            digest = mix(digest, cluster_peak);
            digest = mix(digest, cluster_energy);
            in_cluster = 0;
          }
          bucket = bucket + 1;
        }
        if (in_cluster == 1) {
          digest = mix(digest, cluster_peak);
          digest = mix(digest, cluster_energy);
        }
        digest = mix(digest, beam);
        beam = beam + 1;
      }
      sweep = sweep + 1;
    }
    return digest;
  }
}
