import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
  private static final int[] residual = new int[2304];
  private static final int[] queue = new int[48];
  private static final int[] parent_node = new int[48];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int network = 0;
    while (network < 25) {
      int i = 0;
      while (i < 2304) {
        residual[i] = 0;
        i = i + 1;
      }
      int node_id = 1;
      while (node_id < 47) {
        if (node_id < 13) {
          residual[node_id] = 6 + (node_id * 19 + network * 23) % 37;
        }
        if (node_id > 34) {
          residual[node_id * 48 + 47] = 9 + (node_id * 43 + network * 11) % 29;
        }
        int target = node_id + 1;
        while (target < 47) {
          if ((node_id * 31 + target * 19 + network * 11) % 83 < 11 || target == node_id + 1) {
            residual[node_id * 48 + target] = 1 + (node_id * 13 + target * 29 + network * 37) % 24;
          }
          target = target + 1;
        }
        node_id = node_id + 1;
      }
      int total = 0;
      int searching = 1;
      while (searching > 0) {
        i = 0;
        while (i < 48) {
          parent_node[i] = -1;
          i = i + 1;
        }
        parent_node[0] = 0;
        queue[0] = 0;
        int read_index = 0;
        int write_index = 1;
        while (read_index < write_index && parent_node[47] < 0) {
          node_id = queue[read_index];
          int target = 0;
          while (target < 48) {
            if (parent_node[target] < 0 && residual[node_id * 48 + target] > 0) {
              parent_node[target] = node_id;
              queue[write_index] = target;
              write_index = write_index + 1;
            }
            target = target + 1;
          }
          read_index = read_index + 1;
        }
        if (parent_node[47] < 0) {
          searching = 0;
        } else {
          int water = 1000;
          node_id = 47;
          while (node_id > 0) {
            int from_id = parent_node[node_id];
            int capacity = residual[from_id * 48 + node_id];
            if (capacity < water) {
              water = capacity;
            }
            node_id = from_id;
          }
          node_id = 47;
          while (node_id > 0) {
            int from_id = parent_node[node_id];
            int forward_index = from_id * 48 + node_id;
            int reverse_index = node_id * 48 + from_id;
            residual[forward_index] = residual[forward_index] - water;
            residual[reverse_index] = residual[reverse_index] + water;
            node_id = from_id;
          }
          total = total + water;
        }
      }
      digest = mix(digest, total);
      network = network + 1;
    }
    return digest;
  }
}
