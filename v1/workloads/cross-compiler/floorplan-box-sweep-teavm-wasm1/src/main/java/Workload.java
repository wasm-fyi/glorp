import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Counts intersecting service zones in building plans with bucketed start events and an active box set.
  private static final int[] head_at = new int[256];
  private static final int[] next_box = new int[1025];
  private static final int[] right_edge = new int[1025];
  private static final int[] top_edge = new int[1025];
  private static final int[] bottom_edge = new int[1025];
  private static final int[] active_box = new int[1025];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int floor_id = 0;
    while (floor_id < 24) {
      int x = 0;
      while (x < 256) {
        head_at[x] = 0;
        x = x + 1;
      }
      int box = 1;
      while (box <= 1024) {
        x = ((box * 37 + floor_id * 43) + (box / 13) * 17) % 256;
        int y = (box * 79 + floor_id * 11 + (box % 17) * 7) % 512;
        right_edge[box] = x + 2 + (box * 13 + floor_id) % 35;
        bottom_edge[box] = y;
        top_edge[box] = y + 2 + (box * 11 + floor_id * 17) % 50;
        next_box[box] = head_at[x];
        head_at[x] = box;
        box = box + 1;
      }
      int active_count = 0;
      x = 0;
      while (x < 256) {
        int old = 0;
        int kept = 0;
        while (old < active_count) {
          box = active_box[old];
          if (right_edge[box] > x) {
            active_box[kept] = box;
            kept = kept + 1;
          }
          old = old + 1;
        }
        active_count = kept;
        box = head_at[x];
        while (box > 0) {
          int overlaps = 0;
          int covered = 0;
          int i = 0;
          while (i < active_count) {
            int other = active_box[i];
            int y_lo = bottom_edge[box];
            int y_hi = top_edge[box];
            if (bottom_edge[other] > y_lo) {
              y_lo = bottom_edge[other];
            }
            if (top_edge[other] < y_hi) {
              y_hi = top_edge[other];
            }
            if (y_lo < y_hi) {
              overlaps = overlaps + 1;
              int right = right_edge[box];
              if (right_edge[other] < right) {
                right = right_edge[other];
              }
              covered = covered + (right - x) * (y_hi - y_lo);
            }
            i = i + 1;
          }
          digest = mix(digest, overlaps);
          digest = mix(digest, covered);
          active_box[active_count] = box;
          active_count = active_count + 1;
          box = next_box[box];
        }
        x = x + 1;
      }
      floor_id = floor_id + 1;
    }
    return digest;
  }
}
