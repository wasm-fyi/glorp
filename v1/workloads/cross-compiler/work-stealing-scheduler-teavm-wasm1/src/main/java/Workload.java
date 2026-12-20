import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
  private static final int[] heads = new int[8];
  private static final int[] tails = new int[8];
  private static final int[] task_ids = new int[8192];
  private static final int[] completed = new int[8];
  private static final int[] busy_until = new int[8];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int execution = 0;
    while (execution < 28) {
      int worker = 0;
      while (worker < 8) {
        heads[worker] = 0;
        tails[worker] = 0;
        completed[worker] = 0;
        busy_until[worker] = 0;
        worker = worker + 1;
      }
      int next_task = 1;
      int tick_index = 0;
      int total = 0;
      int stolen = 0;
      while (tick_index < 2048) {
        if (tick_index % 11 == 0 && next_task < 900) {
          worker = (tick_index * 71 + execution * 13) % 8;
          int tail_pos = tails[worker];
          task_ids[worker * 1024 + tail_pos] = next_task;
          tails[worker] = tail_pos + 1;
          next_task = next_task + 1;
        }
        worker = 0;
        while (worker < 8) {
          if (tick_index >= busy_until[worker]) {
            int job = 0;
            if (heads[worker] < tails[worker]) {
              int tail_pos = tails[worker] - 1;
              job = task_ids[worker * 1024 + tail_pos];
              tails[worker] = tail_pos;
            } else {
              int offset = 1;
              while (offset < 8 && job == 0) {
                int victim = (worker + offset) % 8;
                if (tails[victim] - heads[victim] > 1) {
                  int head_pos = heads[victim];
                  job = task_ids[victim * 1024 + head_pos];
                  heads[victim] = head_pos + 1;
                  stolen = stolen + 1;
                }
                offset = offset + 1;
              }
            }
            if (job > 0) {
              int duration = 1 + (job * 71 + execution * 37) % 19;
              busy_until[worker] = tick_index + duration;
              if ((job * 31 + execution) % 7 < 3 && next_task < 898) {
                int tail_pos = tails[worker];
                task_ids[worker * 1024 + tail_pos] = next_task;
                task_ids[worker * 1024 + tail_pos + 1] = next_task + 1;
                tails[worker] = tail_pos + 2;
                next_task = next_task + 2;
              }
              completed[worker] = completed[worker] + duration;
              total = total + 1;
            }
          }
          worker = worker + 1;
        }
        tick_index = tick_index + 1;
      }
      digest = mix(digest, total);
      digest = mix(digest, stolen);
      worker = 0;
      while (worker < 8) {
        digest = mix(digest, completed[worker]);
        worker = worker + 1;
      }
      execution = execution + 1;
    }
    return digest;
  }
}
