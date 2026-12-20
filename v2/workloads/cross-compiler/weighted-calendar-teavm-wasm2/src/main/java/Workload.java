import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Stable sort, binary-search predecessor index, DP and optimal job reconstruction.
  private static final int[] start = new int[384];
  private static final int[] finish = new int[384];
  private static final int[] reward = new int[384];
  private static final int[] prev = new int[384];
  private static final int[] optimum = new int[385];
  private static final int[] take = new int[384];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int calendar = 0;
    while (calendar < 60) {
      int i = 0;
      while (i < 384) {
        int s = (i * 941 + (i / 17) * 53 + calendar * 829) % 4096;
        int e = s + (i * i + calendar * 23) % 127 + 1;
        int w = (i * 127 + calendar * (i % 19)) % 281 + 1;
        int j = i;
        while (j > 0 && finish[j - 1] > e) {
          finish[j] = finish[j - 1];
          reward[j] = reward[j - 1];
          start[j] = start[j - 1];
          j = j - 1;
        }
        finish[j] = e;
        reward[j] = w;
        start[j] = s;
        i = i + 1;
      }
      optimum[0] = 0;
      i = 0;
      while (i < 384) {
        int lo = 0;
        int hi = i;
        while (lo < hi) {
          int mid = (lo + hi) / 2;
          if (finish[mid] <= start[i]) {
            lo = mid + 1;
          } else {
            hi = mid;
          }
        }
        prev[i] = lo;
        int gain = reward[i] + optimum[lo];
        take[i] = 0;
        optimum[i + 1] = optimum[i];
        if (gain > optimum[i]) {
          take[i] = 1;
          optimum[i + 1] = gain;
        }
        i = i + 1;
      }
      i = 384;
      digest = mix(digest, optimum[i]);
      while (i > 0) {
        int j = i - 1;
        if (take[j] != 0) {
          digest = mix(digest, start[j]);
          digest = mix(digest, finish[j]);
          i = prev[j];
        } else {
          i = j;
        }
      }
      calendar = calendar + 1;
    }
    return digest;
  }
}
