using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
    private static readonly int[] dependency_left = new int[1360];
    private static readonly int[] dependency_right = new int[1360];
    private static readonly int[] invalidation = new int[1360];
    private static readonly int[] visited_pass = new int[1360];
    private static readonly int[] job_duration = new int[1360];
    private static readonly int[] schedule = new int[1360];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var checkout_id = 0;
      while (checkout_id < 24) {
        var node_id = 0;
        while (node_id < 1360) {
          var stage = node_id / 16;
          if (stage == 0) {
            dependency_left[node_id] = node_id;
            dependency_right[node_id] = node_id;
          } else {
            var parent_base = (stage - 1) * 16;
            var stripe = (node_id * 31 + checkout_id * 17) % 16;
            dependency_left[node_id] = parent_base + stripe;
            dependency_right[node_id] = parent_base + (stripe + 1 + stage % 11) % 16;
          }
          invalidation[node_id] = 0;
          visited_pass[node_id] = 0;
          schedule[node_id] = 0;
          job_duration[node_id] = 1 + (node_id * 47 + checkout_id * 31 + stage * 17) % 59;
          node_id = node_id + 1;
        }
        var update = 0;
        while (update < 4) {
          var leaf = (checkout_id * 31 + update * 47 + update / 7) % 16;
          invalidation[leaf] = update + 1;
          var lower = 16 + (checkout_id * 71 + update * 13) % 640;
          invalidation[lower] = update + 1;
          var wave = 0;
          var changed = 1;
          while (changed > 0) {
            changed = 0;
            node_id = 1360;
            while (node_id > 16) {
              node_id = node_id - 1;
              if (invalidation[node_id] < update + 1) {
                var left = dependency_left[node_id];
                var right = dependency_right[node_id];
                if (invalidation[left] == update + 1 || invalidation[right] == update + 1) {
                  invalidation[node_id] = update + 1;
                  visited_pass[node_id] = wave + 1;
                  changed = changed + 1;
                }
              }
            }
            wave = wave + 1;
          }
          node_id = 0;
          var duration = 0;
          while (node_id < 1360) {
            if (invalidation[node_id] == update + 1) {
              var delay = 0;
              if (node_id >= 16) {
                var left = dependency_left[node_id];
                var right = dependency_right[node_id];
                if (invalidation[left] == update + 1) {
                  delay = schedule[left];
                }
                if (invalidation[right] == update + 1 && schedule[right] > delay) {
                  delay = schedule[right];
                }
              }
              duration = delay + job_duration[node_id];
              schedule[node_id] = duration;
              digest = mix(digest, 17 * duration + visited_pass[node_id]);
              visited_pass[node_id] = 0;
            }
            node_id = node_id + 1;
          }
          digest = mix(digest, wave);
          update = update + 1;
        }
        checkout_id = checkout_id + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
