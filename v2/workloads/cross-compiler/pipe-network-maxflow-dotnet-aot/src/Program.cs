using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Resolves bounded municipal pipe throughput with residual augmenting paths and saturated outlet accounting.
    private static readonly int[] residual = new int[2304];
    private static readonly int[] queue = new int[48];
    private static readonly int[] parent_node = new int[48];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var network = 0;
      while (network < 25) {
        var i = 0;
        while (i < 2304) {
          residual[i] = 0;
          i = i + 1;
        }
        var node_id = 1;
        while (node_id < 47) {
          if (node_id < 13) {
            residual[node_id] = 6 + (node_id * 19 + network * 23) % 37;
          }
          if (node_id > 34) {
            residual[node_id * 48 + 47] = 9 + (node_id * 43 + network * 11) % 29;
          }
          var target = node_id + 1;
          while (target < 47) {
            if ((node_id * 31 + target * 19 + network * 11) % 83 < 11 || target == node_id + 1) {
              residual[node_id * 48 + target] = 1 + (node_id * 13 + target * 29 + network * 37) % 24;
            }
            target = target + 1;
          }
          node_id = node_id + 1;
        }
        var total = 0;
        var searching = 1;
        while (searching > 0) {
          i = 0;
          while (i < 48) {
            parent_node[i] = -1;
            i = i + 1;
          }
          parent_node[0] = 0;
          queue[0] = 0;
          var read_index = 0;
          var write_index = 1;
          while (read_index < write_index && parent_node[47] < 0) {
            node_id = queue[read_index];
            var target_2 = 0;
            while (target_2 < 48) {
              if (parent_node[target_2] < 0 && residual[node_id * 48 + target_2] > 0) {
                parent_node[target_2] = node_id;
                queue[write_index] = target_2;
                write_index = write_index + 1;
              }
              target_2 = target_2 + 1;
            }
            read_index = read_index + 1;
          }
          if (parent_node[47] < 0) {
            searching = 0;
          } else {
            var water = 1000;
            node_id = 47;
            while (node_id > 0) {
              var from_id = parent_node[node_id];
              var capacity = residual[from_id * 48 + node_id];
              if (capacity < water) {
                water = capacity;
              }
              node_id = from_id;
            }
            node_id = 47;
            while (node_id > 0) {
              var from_id_2 = parent_node[node_id];
              var forward_index = from_id_2 * 48 + node_id;
              var reverse_index = node_id * 48 + from_id_2;
              residual[forward_index] = residual[forward_index] - water;
              residual[reverse_index] = residual[reverse_index] + water;
              node_id = from_id_2;
            }
            total = total + water;
          }
        }
        digest = mix(digest, total);
        network = network + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
