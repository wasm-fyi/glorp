import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Schedules conflicting simulation constraints into independent update batches using greedy incidence coloring.
  private static final int[] incident = new int[1536];
  private static final int[] incidence_next = new int[3072];
  private static final int[] incidence_item = new int[3072];
  private static final int[] forbidden = new int[128];
  private static final int[] batch_color = new int[1536];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int scene = 0;
    while (scene < 32) {
      int node_id = 0;
      while (node_id < 1536) {
        incident[node_id] = 0;
        node_id = node_id + 1;
      }
      int color = 0;
      while (color < 128) {
        forbidden[color] = 0;
        color = color + 1;
      }
      int edge = 0;
      while (edge < 1536) {
        int first = (edge * 71 + (edge / 11) * 47 + scene * 29) % 1536;
        int second = (first + 1 + (edge * 31 + scene * 17) % 53) % 1536;
        int side_id = 0;
        while (side_id < 2) {
          node_id = first;
          if (side_id == 1) {
            node_id = second;
          }
          int item = incident[node_id];
          while (item > 0) {
            int prev = incidence_item[item - 1];
            color = batch_color[prev];
            forbidden[color] = edge + 1;
            item = incidence_next[item - 1];
          }
          side_id = side_id + 1;
        }
        color = 0;
        while (forbidden[color] == edge + 1) {
          color = color + 1;
        }
        batch_color[edge] = color;
        int base = 2 * edge;
        incidence_item[base] = edge;
        incidence_item[base + 1] = edge;
        incidence_next[base] = incident[first];
        incidence_next[base + 1] = incident[second];
        incident[first] = base + 1;
        incident[second] = base + 2;
        digest = mix(digest, color);
        edge = edge + 1;
      }
      scene = scene + 1;
    }
    return digest;
  }
}
