using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Finds strongly connected package dependency groups using iterative post-order traversal and a compressed transpose.
    private static readonly int[] inputs = new int[2048];
    private static readonly int[] rev_start = new int[513];
    private static readonly int[] reverse_next = new int[513];
    private static readonly int[] reverse_edge = new int[2048];
    private static readonly int[] visited = new int[512];
    private static readonly int[] component_label = new int[512];
    private static readonly int[] vertex_stack = new int[512];
    private static readonly int[] edge_stack = new int[512];
    private static readonly int[] finish_order = new int[512];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var repository = 0;
      while (repository < 24) {
        var vertex = 0;
        while (vertex <= 512) {
          rev_start[vertex] = 0;
          vertex = vertex + 1;
        }
        vertex = 0;
        while (vertex < 512) {
          visited[vertex] = 0;
          component_label[vertex] = 0;
          var j = 0;
          while (j < 4) {
            var target = (vertex / 32) * 32 + (vertex * (j + 3) + j * 17 + repository * 11) % 32;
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
        var edge = 0;
        while (edge < 2048) {
          var target_2 = inputs[edge];
          var slot = reverse_next[target_2];
          reverse_edge[slot] = edge / 4;
          reverse_next[target_2] = slot + 1;
          edge = edge + 1;
        }
        var finished = 0;
        var root = 0;
        while (root < 512) {
          if (visited[root] == 0) {
            visited[root] = 1;
            vertex_stack[0] = root;
            edge_stack[0] = 0;
            var depth = 1;
            while (depth > 0) {
              vertex = vertex_stack[depth - 1];
              var probe = edge_stack[depth - 1];
              if (probe == 4) {
                finish_order[finished] = vertex;
                finished = finished + 1;
                depth = depth - 1;
              } else {
                edge_stack[depth - 1] = probe + 1;
                var target_3 = inputs[vertex * 4 + probe];
                if (visited[target_3] == 0) {
                  visited[target_3] = 1;
                  vertex_stack[depth] = target_3;
                  edge_stack[depth] = 0;
                  depth = depth + 1;
                }
              }
            }
          }
          root = root + 1;
        }
        var group = 1;
        while (finished > 0) {
          finished = finished - 1;
          root = finish_order[finished];
          if (component_label[root] == 0) {
            component_label[root] = group;
            vertex_stack[0] = root;
            var depth_2 = 1;
            var size = 0;
            var smallest = root;
            while (depth_2 > 0) {
              depth_2 = depth_2 - 1;
              vertex = vertex_stack[depth_2];
              size = size + 1;
              if (vertex < smallest) {
                smallest = vertex;
              }
              edge = rev_start[vertex];
              var limit = rev_start[vertex + 1];
              while (edge < limit) {
                var target_4 = reverse_edge[edge];
                if (component_label[target_4] == 0) {
                  component_label[target_4] = group;
                  vertex_stack[depth_2] = target_4;
                  depth_2 = depth_2 + 1;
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
            var encoded = component_label[vertex];
            digest = mix(digest, vertex);
            digest = mix(digest, encoded / 1024);
          }
          vertex = vertex + 1;
        }
        repository = repository + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
