using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Replays a dynamically expanding job stream across worker deques with bounded work stealing and deterministic placement.
    private static readonly int[] heads = new int[8];
    private static readonly int[] tails = new int[8];
    private static readonly int[] task_ids = new int[8192];
    private static readonly int[] completed = new int[8];
    private static readonly int[] busy_until = new int[8];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var execution = 0;
      while (execution < 28) {
        var worker = 0;
        while (worker < 8) {
          heads[worker] = 0;
          tails[worker] = 0;
          completed[worker] = 0;
          busy_until[worker] = 0;
          worker = worker + 1;
        }
        var next_task = 1;
        var tick_index = 0;
        var total = 0;
        var stolen = 0;
        while (tick_index < 2048) {
          if (tick_index % 11 == 0 && next_task < 900) {
            worker = (tick_index * 71 + execution * 13) % 8;
            var tail_pos = tails[worker];
            task_ids[worker * 1024 + tail_pos] = next_task;
            tails[worker] = tail_pos + 1;
            next_task = next_task + 1;
          }
          worker = 0;
          while (worker < 8) {
            if (tick_index >= busy_until[worker]) {
              var job = 0;
              if (heads[worker] < tails[worker]) {
                var tail_pos_2 = tails[worker] - 1;
                job = task_ids[worker * 1024 + tail_pos_2];
                tails[worker] = tail_pos_2;
              } else {
                var offset = 1;
                while (offset < 8 && job == 0) {
                  var victim = (worker + offset) % 8;
                  if (tails[victim] - heads[victim] > 1) {
                    var head_pos = heads[victim];
                    job = task_ids[victim * 1024 + head_pos];
                    heads[victim] = head_pos + 1;
                    stolen = stolen + 1;
                  }
                  offset = offset + 1;
                }
              }
              if (job > 0) {
                var duration = 1 + (job * 71 + execution * 37) % 19;
                busy_until[worker] = tick_index + duration;
                if ((job * 31 + execution) % 7 < 3 && next_task < 898) {
                  var tail_pos_3 = tails[worker];
                  task_ids[worker * 1024 + tail_pos_3] = next_task;
                  task_ids[worker * 1024 + tail_pos_3 + 1] = next_task + 1;
                  tails[worker] = tail_pos_3 + 2;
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

    public static int Main() => Reconcile();
}
