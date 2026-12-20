import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.
  private static final int[] inputs = new int[2048];
  private static final int[] rev_start = new int[513];
  private static final int[] reverse_next = new int[513];
  private static final int[] reverse_edge = new int[2048];
  private static final int[] visited = new int[512];
  private static final int[] component_label = new int[512];
  private static final int[] vertex_stack = new int[512];
  private static final int[] edge_stack = new int[512];
  private static final int[] finish_order = new int[512];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int repository = 0;
    while (repository < 24) {
      int vertex = 0;
      while (vertex <= 512) {
        rev_start[vertex] = 0;
        vertex = vertex + 1;
      }
      vertex = 0;
      while (vertex < 512) {
        visited[vertex] = 0;
        component_label[vertex] = 0;
        int j = 0;
        while (j < 4) {
          int target = (vertex / 32) * 32 + (vertex * (j + 3) + j * 17 + repository * 11) % 32;
          if (j == 3 && vertex < 480 && (vertex + repository) % 19 == 0) {
            target = target + 32;
          }
          inputs[vertex * 4 + j] = target;
          rev_start[target + 1] = rev_start[target + 1] + 1;
          j = j + 1;
        }
        vertex = vertex + 1;
      }
      vertex = 0;
      while (vertex < 512) {
        rev_start[vertex + 1] = rev_start[vertex + 1] + rev_start[vertex];
        reverse_next[vertex] = rev_start[vertex];
        vertex = vertex + 1;
      }
      int edge = 0;
      while (edge < 2048) {
        int target = inputs[edge];
        int slot = reverse_next[target];
        reverse_edge[slot] = edge / 4;
        reverse_next[target] = slot + 1;
        edge = edge + 1;
      }
      int finished = 0;
      int root = 0;
      while (root < 512) {
        if (visited[root] == 0) {
          visited[root] = 1;
          vertex_stack[0] = root;
          edge_stack[0] = 0;
          int depth = 1;
          while (depth > 0) {
            vertex = vertex_stack[depth - 1];
            int probe = edge_stack[depth - 1];
            if (probe == 4) {
              finish_order[finished] = vertex;
              finished = finished + 1;
              depth = depth - 1;
            } else {
              edge_stack[depth - 1] = probe + 1;
              int target = inputs[vertex * 4 + probe];
              if (visited[target] == 0) {
                visited[target] = 1;
                vertex_stack[depth] = target;
                edge_stack[depth] = 0;
                depth = depth + 1;
              }
            }
          }
        }
        root = root + 1;
      }
      int group = 1;
      while (finished > 0) {
        finished = finished - 1;
        root = finish_order[finished];
        if (component_label[root] == 0) {
          component_label[root] = group;
          vertex_stack[0] = root;
          int depth = 1;
          int size = 0;
          int smallest = root;
          while (depth > 0) {
            depth = depth - 1;
            vertex = vertex_stack[depth];
            size = size + 1;
            if (vertex < smallest) {
              smallest = vertex;
            }
            edge = rev_start[vertex];
            int limit = rev_start[vertex + 1];
            while (edge < limit) {
              int target = reverse_edge[edge];
              if (component_label[target] == 0) {
                component_label[target] = group;
                vertex_stack[depth] = target;
                depth = depth + 1;
              }
              edge = edge + 1;
            }
          }
          component_label[smallest] = 512 + size * 1024;
          group = group + 1;
        }
      }
      vertex = 0;
      while (vertex < 512) {
        if (component_label[vertex] > 512) {
          int encoded = component_label[vertex];
          digest = mix(digest, vertex);
          digest = mix(digest, encoded / 1024);
        }
        vertex = vertex + 1;
      }
      repository = repository + 1;
    }
    return digest;
  }
}
