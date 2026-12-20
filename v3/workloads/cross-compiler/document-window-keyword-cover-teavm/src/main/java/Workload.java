import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
  private static final int[] terms = new int[2048];
  private static final int[] required = new int[64];
  private static final int[] seen = new int[64];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int volume = 0;
    while (volume < 26) {
      int pos = 0;
      while (pos < 2048) {
        terms[pos] = (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64;
        pos = pos + 1;
      }
      int request = 0;
      while (request < 80) {
        int term = 0;
        while (term < 64) {
          required[term] = 0;
          seen[term] = 0;
          term = term + 1;
        }
        int remaining = 5 + request % 11;
        int size = remaining;
        int keyword = 0;
        while (keyword < size) {
          term = (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64;
          required[term] = required[term] + 1;
          keyword = keyword + 1;
        }
        int left = 0;
        int right = 0;
        int best = 2049;
        int earliest = 2048;
        while (right < 2048) {
          term = terms[right];
          if (seen[term] < required[term]) {
            remaining = remaining - 1;
          }
          seen[term] = seen[term] + 1;
          while (remaining == 0) {
            int length = right - left + 1;
            if (length < best) {
              best = length;
              earliest = left;
            }
            term = terms[left];
            seen[term] = seen[term] - 1;
            if (seen[term] < required[term]) {
              remaining = remaining + 1;
            }
            left = left + 1;
          }
          right = right + 1;
        }
        digest = mix(digest, earliest);
        digest = mix(digest, best);
        request = request + 1;
      }
      volume = volume + 1;
    }
    return digest;
  }
}
