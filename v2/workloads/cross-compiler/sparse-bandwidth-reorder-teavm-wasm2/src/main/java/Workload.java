import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Reorders sparse mesh rows with degree-sorted breadth-first passes and measures the resulting matrix bandwidth.
  private static final int[] head_edge = new int[384];
  private static final int[] edge_next = new int[3072];
  private static final int[] target_node = new int[3072];
  private static final int[] degrees = new int[384];
  private static final int[] order_id = new int[384];
  private static final int[] queue = new int[384];
  private static final int[] candidates = new int[384];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int mesh_case = 0;
    while (mesh_case < 24) {
      int vertex = 0;
      while (vertex < 384) {
        head_edge[vertex] = 0;
        degrees[vertex] = 0;
        order_id[vertex] = -1;
        vertex = vertex + 1;
      }
      int edge = 0;
      vertex = 0;
      while (vertex < 384) {
        int side_no = 0;
        while (side_no < 3) {
          int destination = (vertex + 1 + (vertex * (side_no + 7) + mesh_case * 13 + side_no * 17) % 79) % 384;
          if (side_no == 0) {
            destination = (vertex + 1) % 384;
          }
          target_node[edge] = destination;
          edge_next[edge] = head_edge[vertex];
          head_edge[vertex] = edge + 1;
          target_node[edge + 1] = vertex;
          edge_next[edge + 1] = head_edge[destination];
          head_edge[destination] = edge + 2;
          degrees[vertex] = degrees[vertex] + 1;
          degrees[destination] = degrees[destination] + 1;
          edge = edge + 2;
          side_no = side_no + 1;
        }
        vertex = vertex + 1;
      }
      int root = 0;
      vertex = 1;
      while (vertex < 384) {
        if (degrees[vertex] < degrees[root]) {
          root = vertex;
        }
        vertex = vertex + 1;
      }
      int read_index = 0;
      int write_index = 1;
      order_id[root] = 0;
      queue[0] = root;
      while (read_index < write_index) {
        vertex = queue[read_index];
        edge = head_edge[vertex];
        int candidate_count = 0;
        while (edge > 0) {
          int neighbor = target_node[edge - 1];
          if (order_id[neighbor] < 0) {
            order_id[neighbor] = 0;
            int position = candidate_count;
            int key = degrees[neighbor] * 384 + neighbor;
            int sorting = 1;
            while (position > 0 && sorting > 0) {
              int previous_id = candidates[position - 1];
              if (degrees[previous_id] * 384 + previous_id > key) {
                candidates[position] = previous_id;
                position = position - 1;
              } else {
                sorting = 0;
              }
            }
            candidates[position] = neighbor;
            candidate_count = candidate_count + 1;
          }
          edge = edge_next[edge - 1];
        }
        int i = 0;
        while (i < candidate_count) {
          int neighbor = candidates[i];
          order_id[neighbor] = write_index;
          queue[write_index] = neighbor;
          write_index = write_index + 1;
          i = i + 1;
        }
        read_index = read_index + 1;
      }
      int prior_width = 0;
      int reordered_width = 0;
      int distance_sum = 0;
      vertex = 0;
      while (vertex < 384) {
        edge = head_edge[vertex];
        while (edge > 0) {
          int neighbor = target_node[edge - 1];
          int old_delta = vertex - neighbor;
          int new_delta = order_id[vertex] - order_id[neighbor];
          if (old_delta < 0) {
            old_delta = 0 - old_delta;
          }
          if (new_delta < 0) {
            new_delta = 0 - new_delta;
          }
          if (old_delta > prior_width) {
            prior_width = old_delta;
          }
          if (new_delta > reordered_width) {
            reordered_width = new_delta;
          }
          distance_sum = distance_sum + new_delta;
          edge = edge_next[edge - 1];
        }
        vertex = vertex + 1;
      }
      digest = mix(digest, prior_width);
      digest = mix(digest, reordered_width);
      digest = mix(digest, distance_sum);
      mesh_case = mesh_case + 1;
    }
    return digest;
  }
}
