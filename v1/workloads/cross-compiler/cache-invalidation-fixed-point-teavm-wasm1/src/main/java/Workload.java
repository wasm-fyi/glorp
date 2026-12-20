import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Expands overlapping build-cache invalidations through layered package dependencies, then schedules dirty outputs.
  private static final int[] dependency_left = new int[1360];
  private static final int[] dependency_right = new int[1360];
  private static final int[] invalidation = new int[1360];
  private static final int[] visited_pass = new int[1360];
  private static final int[] job_duration = new int[1360];
  private static final int[] schedule = new int[1360];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int checkout_id = 0;
    while (checkout_id < 24) {
      int node_id = 0;
      while (node_id < 1360) {
        int stage = node_id / 16;
        if (stage == 0) {
          dependency_left[node_id] = node_id;
          dependency_right[node_id] = node_id;
        } else {
          int parent_base = (stage - 1) * 16;
          int stripe = (node_id * 31 + checkout_id * 17) % 16;
          dependency_left[node_id] = parent_base + stripe;
          dependency_right[node_id] = parent_base + (stripe + 1 + stage % 11) % 16;
        }
        invalidation[node_id] = 0;
        visited_pass[node_id] = 0;
        schedule[node_id] = 0;
        job_duration[node_id] = 1 + (node_id * 47 + checkout_id * 31 + stage * 17) % 59;
        node_id = node_id + 1;
      }
      int update = 0;
      while (update < 4) {
        int leaf = (checkout_id * 31 + update * 47 + update / 7) % 16;
        invalidation[leaf] = update + 1;
        int lower = 16 + (checkout_id * 71 + update * 13) % 640;
        invalidation[lower] = update + 1;
        int wave = 0;
        int changed = 1;
        while (changed > 0) {
          changed = 0;
          node_id = 1360;
          while (node_id > 16) {
            node_id = node_id - 1;
            if (invalidation[node_id] < update + 1) {
              int left = dependency_left[node_id];
              int right = dependency_right[node_id];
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
        int duration = 0;
        while (node_id < 1360) {
          if (invalidation[node_id] == update + 1) {
            int delay = 0;
            if (node_id >= 16) {
              int left = dependency_left[node_id];
              int right = dependency_right[node_id];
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
}
