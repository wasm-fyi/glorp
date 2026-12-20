import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Builds a counted radix trie for inventory label collation and answers observed-prefix queries.
  private static final int[] children = new int[131072];
  private static final int[] counts = new int[8192];
  private static final int[] letters = new int[15];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int depot = 0;
    while (depot < 12) {
      int pos = 0;
      while (pos < 131072) {
        children[pos] = 0;
        pos = pos + 1;
      }
      int item = 0;
      int next_node = 1;
      while (item < 512) {
        int length = 5 + (item * 17 + depot) % 8;
        pos = 0;
        while (pos < length) {
          int symbol = ((item / 11) * (pos + 7) * 13 + item * (19 + pos) + depot * 5) % 16;
          if (pos < 3) {
            symbol = ((item / 19) * (pos + 7) + depot * 3) % 16;
          }
          letters[pos] = symbol;
          pos = pos + 1;
        }
        int node_id = 0;
        pos = 0;
        while (pos < length) {
          int edge = node_id * 16 + letters[pos];
          int child = children[edge];
          if (child == 0) {
            child = next_node;
            next_node = next_node + 1;
            children[edge] = child;
            counts[child] = 0;
          }
          counts[child] = counts[child] + 1;
          node_id = child;
          pos = pos + 1;
        }
        node_id = 0;
        pos = 0;
        while (pos < length - 2) {
          node_id = children[node_id * 16 + letters[pos]];
          digest = mix(digest, counts[node_id]);
          pos = pos + 1;
        }
        item = item + 1;
      }
      digest = mix(digest, next_node);
      depot = depot + 1;
    }
    return digest;
  }
}
