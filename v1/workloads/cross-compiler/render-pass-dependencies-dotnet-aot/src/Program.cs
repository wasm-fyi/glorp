using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Resolves render-pass prerequisites into execution order and computes the resource graph critical path.
    private static readonly int[] consumers = new int[3072];
    private static readonly int[] edge_next = new int[3072];
    private static readonly int[] head_out = new int[1024];
    private static readonly int[] indegree = new int[1024];
    private static readonly int[] earliest = new int[1024];
    private static readonly int[] durations = new int[1024];
    private static readonly int[] pending = new int[1024];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var scene = 0;
      while (scene < 32) {
        var pass_id = 0;
        while (pass_id < 1024) {
          head_out[pass_id] = 0;
          indegree[pass_id] = 0;
          earliest[pass_id] = 0;
          durations[pass_id] = 1 + (pass_id * 19 + (pass_id / 17) * 31 + scene * 13) % 57;
          pass_id = pass_id + 1;
        }
        var edge = 0;
        pass_id = 1;
        while (pass_id < 1024) {
          var count = 1 + (pass_id * 31 + scene * 11) % 3;
          var j = 0;
          while (j < count) {
            var producer = (pass_id * (19 + j) + scene * (13 + j * 19) + (pass_id / 31) * 11) % pass_id;
            consumers[edge] = pass_id;
            edge_next[edge] = head_out[producer];
            head_out[producer] = edge + 1;
            indegree[pass_id] = indegree[pass_id] + 1;
            edge = edge + 1;
            j = j + 1;
          }
          pass_id = pass_id + 1;
        }
        var read_index = 0;
        var write_index = 1;
        pending[0] = 0;
        while (read_index < write_index) {
          pass_id = pending[read_index];
          edge = head_out[pass_id];
          var finish = earliest[pass_id] + durations[pass_id];
          while (edge > 0) {
            var consumer = consumers[edge - 1];
            if (finish > earliest[consumer]) {
              earliest[consumer] = finish;
            }
            indegree[consumer] = indegree[consumer] - 1;
            if (indegree[consumer] == 0) {
              pending[write_index] = consumer;
              write_index = write_index + 1;
            }
            edge = edge_next[edge - 1];
          }
          read_index = read_index + 1;
        }
        pass_id = 0;
        while (pass_id < 1024) {
          digest = mix(digest, earliest[pass_id]);
          pass_id = pass_id + 1;
        }
        digest = mix(digest, write_index);
        scene = scene + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
