import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Builds a minimum-cost fiber network from bucketed survey links with path-compressed disjoint sets.
  private static final int[] head_weight = new int[257];
  private static final int[] next_edge = new int[3073];
  private static final int[] from_node = new int[3073];
  private static final int[] to_node = new int[3073];
  private static final int[] leader = new int[512];
  private static final int[] size_group = new int[512];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int district = 0;
    while (district < 24) {
      int weight = 0;
      while (weight < 257) {
        head_weight[weight] = 0;
        weight = weight + 1;
      }
      int node_id = 0;
      while (node_id < 512) {
        leader[node_id] = node_id;
        size_group[node_id] = 1;
        node_id = node_id + 1;
      }
      int edge = 1;
      while (edge <= 3072) {
        int from_id = (edge * 31 + (edge / 19) * 71 + district * 43) % 512;
        int to_id = (from_id + 1 + (edge * 173 + district * 13) % 511) % 512;
        weight = 1 + (edge * 97 + (edge / 37) * 29 + district * 137) % 256;
        if (edge <= 512) {
          from_id = edge - 1;
          to_id = edge % 512;
        }
        from_node[edge] = from_id;
        to_node[edge] = to_id;
        next_edge[edge] = head_weight[weight];
        head_weight[weight] = edge;
        edge = edge + 1;
      }
      int connected = 0;
      int total = 0;
      weight = 1;
      while (weight < 257 && connected < 511) {
        edge = head_weight[weight];
        while (edge > 0 && connected < 511) {
          int a = from_node[edge];
          int b = to_node[edge];
          while (leader[a] != a) {
            int prior = leader[a];
            leader[a] = leader[prior];
            a = leader[a];
          }
          while (leader[b] != b) {
            int prior = leader[b];
            leader[b] = leader[prior];
            b = leader[b];
          }
          if (a != b) {
            if (size_group[a] < size_group[b]) {
              int swap = a;
              a = b;
              b = swap;
            }
            leader[b] = a;
            size_group[a] = size_group[a] + size_group[b];
            connected = connected + 1;
            total = total + weight;
          }
          edge = next_edge[edge];
        }
        weight = weight + 1;
      }
      digest = mix(digest, total);
      digest = mix(digest, connected);
      district = district + 1;
    }
    return digest;
  }
}
