import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Computes exact nearest-hub squared distances with separable one-dimensional lower envelopes.
  private static final int[] base_map = new int[3072];
  private static final int[] horizontal = new int[3072];
  private static final int[] result_map = new int[3072];
  private static final int[] ridge = new int[64];
  private static final int[] boundary = new int[64];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int district = 0;
    while (district < 22) {
      int x = 0;
      while (x < 3072) {
        base_map[x] = 16384;
        if ((x * 97 + (x / 29) * 43 + 17 * district) % 199 < 4) {
          base_map[x] = 0;
        }
        x = x + 1;
      }
      int axis = 0;
      while (axis < 2) {
        int lines = 48;
        int span = 64;
        int stride = 1;
        if (axis == 1) {
          lines = 64;
          span = 48;
          stride = 64;
        }
        int line_id = 0;
        while (line_id < lines) {
          int origin = line_id * 64;
          if (axis == 1) {
            origin = line_id;
          }
          int size = 1;
          ridge[0] = 0;
          boundary[0] = -16384;
          int pos = 1;
          while (pos < span) {
            int p = origin + pos * stride;
            int current = base_map[p];
            if (axis == 1) {
              current = horizontal[p];
            }
            int start_at = 0;
            int searching = 1;
            while (searching > 0) {
              int prior = ridge[size - 1];
              int q = origin + prior * stride;
              int previous = base_map[q];
              if (axis == 1) {
                previous = horizontal[q];
              }
              int numerator = current + pos * pos - previous - prior * prior;
              int denominator = 2 * (pos - prior);
              start_at = numerator / denominator;
              if (numerator > 0 && numerator % denominator > 0) {
                start_at = start_at + 1;
              }
              if (start_at > boundary[size - 1]) {
                searching = 0;
              } else {
                size = size - 1;
              }
            }
            ridge[size] = pos;
            boundary[size] = start_at;
            size = size + 1;
            pos = pos + 1;
          }
          int v = 0;
          pos = 0;
          while (pos < span) {
            int next_id = v + 1;
            int choosing = 1;
            while (next_id < size && choosing > 0) {
              if (boundary[next_id] <= pos) {
                v = next_id;
                next_id = next_id + 1;
              } else {
                choosing = 0;
              }
            }
            int source_id = ridge[v];
            int delta = pos - source_id;
            int q = origin + source_id * stride;
            int p = origin + pos * stride;
            if (axis == 0) {
              horizontal[p] = base_map[q] + delta * delta;
            } else {
              result_map[p] = horizontal[q] + delta * delta;
            }
            pos = pos + 1;
          }
          line_id = line_id + 1;
        }
        axis = axis + 1;
      }
      x = 0;
      while (x < 3072) {
        digest = mix(digest, result_map[x]);
        x = x + 1;
      }
      district = district + 1;
    }
    return digest;
  }
}
