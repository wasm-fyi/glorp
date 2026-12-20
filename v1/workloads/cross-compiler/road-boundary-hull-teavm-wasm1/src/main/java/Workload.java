import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Constructs convex parcel boundaries using an integer monotone-chain hull over bucket-sorted survey points.
  private static final int[] x_values = new int[768];
  private static final int[] y_values = new int[768];
  private static final int[] bucket_head = new int[1024];
  private static final int[] bucket_next = new int[769];
  private static final int[] hull_stack = new int[1536];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int parcel = 0;
    while (parcel < 26) {
      int x = 0;
      while (x < 1024) {
        bucket_head[x] = 0;
        x = x + 1;
      }
      int point = 1;
      while (point <= 768) {
        x = (point * 89 + parcel * 31) % 1024;
        bucket_next[point] = bucket_head[x];
        bucket_head[x] = point;
        point = point + 1;
      }
      x = 0;
      point = 0;
      while (x < 1024) {
        int candidate = bucket_head[x];
        if (candidate > 0) {
          x_values[point] = x;
          y_values[point] = (candidate * 83 + (candidate / 17) * 59 + parcel * 23) % 1024;
          point = point + 1;
        }
        x = x + 1;
      }
      int used = 0;
      int pass_id = 0;
      while (pass_id < 2) {
        int c = 0;
        int threshold = used;
        while (c < point) {
          int i = c;
          if (pass_id > 0) {
            i = point - c - 1;
          }
          int dropping = 1;
          while (used >= threshold + 2 && dropping > 0) {
            int a = hull_stack[used - 2];
            int b = hull_stack[used - 1];
            int turn = (x_values[b] - x_values[a]) * (y_values[i] - y_values[a]) - (y_values[b] - y_values[a]) * (x_values[i] - x_values[a]);
            if (turn <= 0) {
              used = used - 1;
            } else {
              dropping = 0;
            }
          }
          hull_stack[used] = i;
          used = used + 1;
          c = c + 1;
        }
        used = used - 1;
        pass_id = pass_id + 1;
      }
      int i = 0;
      int area2 = 0;
      while (i < used) {
        int current = hull_stack[i];
        int successor = hull_stack[(i + 1) % used];
        area2 = area2 + x_values[current] * y_values[successor] - y_values[current] * x_values[successor];
        i = i + 1;
      }
      digest = mix(digest, used);
      digest = mix(digest, area2);
      parcel = parcel + 1;
    }
    return digest;
  }
}
