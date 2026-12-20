using System.Runtime.CompilerServices;

internal static class BasinDispatch
{
    private static int mix(int digest, int value) => (digest * 31 + value) % 16777213;

    // Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
    private static readonly int[] queue_head = new int[8];
    private static readonly int[] queue_tail = new int[8];
    private static readonly int[] remaining = new int[8193];
    private static readonly int[] arrival = new int[8193];
    private static readonly int[] next_ticket = new int[8193];
    private static readonly int[] promoted = new int[8193];
    [MethodImpl(MethodImplOptions.NoInlining)]
    public static int Reconcile() {
      var digest = 17;
      var desk = 0;
      while (desk < 34) {
        var queue_id = 0;
        while (queue_id < 8) {
          queue_head[queue_id] = 0;
          queue_tail[queue_id] = 0;
          queue_id = queue_id + 1;
        }
        var next_id = 1;
        var tick = 0;
        var finished = 0;
        var waiting = 0;
        while (tick < 4880) {
          if ((tick * 19 + desk * 17) % 13 < 4) {
            var ticket = next_id;
            next_id = next_id + 1;
            queue_id = (ticket * 71 + (ticket / 17) * 53 + desk * 31) % 8;
            remaining[ticket] = 1 + (ticket * 43 + desk * 17) % 13;
            arrival[ticket] = tick;
            promoted[ticket] = 0;
            next_ticket[ticket] = 0;
            if (queue_head[queue_id] == 0) {
              queue_head[queue_id] = ticket;
            } else {
              var tail_pos = queue_tail[queue_id];
              next_ticket[tail_pos] = ticket;
            }
            queue_tail[queue_id] = ticket;
          }
          queue_id = 7;
          while (queue_id > 0) {
            var ticket_2 = queue_head[queue_id];
            if (ticket_2 > 0 && tick - arrival[ticket_2] > 240 - 17 * queue_id) {
              queue_head[queue_id] = next_ticket[ticket_2];
              if (queue_head[queue_id] == 0) {
                queue_tail[queue_id] = 0;
              }
              next_ticket[ticket_2] = 0;
              promoted[ticket_2] = promoted[ticket_2] + 1;
              var faster = queue_id - 1;
              if (queue_head[faster] == 0) {
                queue_head[faster] = ticket_2;
              } else {
                var tail_pos_2 = queue_tail[faster];
                next_ticket[tail_pos_2] = ticket_2;
              }
              queue_tail[faster] = ticket_2;
            }
            queue_id = queue_id - 1;
          }
          queue_id = 0;
          var scheduled = 0;
          while (queue_id < 8 && scheduled == 0) {
            if (queue_head[queue_id] != 0) {
              scheduled = queue_id + 1;
            }
            queue_id = queue_id + 1;
          }
          if (scheduled > 0) {
            queue_id = scheduled - 1;
            var ticket_3 = queue_head[queue_id];
            remaining[ticket_3] = remaining[ticket_3] - 1;
            queue_head[queue_id] = next_ticket[ticket_3];
            if (queue_head[queue_id] == 0) {
              queue_tail[queue_id] = 0;
            }
            if (remaining[ticket_3] == 0) {
              finished = finished + 1;
              waiting = waiting + tick - arrival[ticket_3];
              digest = mix(digest, ticket_3);
              digest = mix(digest, promoted[ticket_3]);
            } else {
              next_ticket[ticket_3] = 0;
              if (queue_head[queue_id] == 0) {
                queue_head[queue_id] = ticket_3;
              } else {
                var tail_pos_3 = queue_tail[queue_id];
                next_ticket[tail_pos_3] = ticket_3;
              }
              queue_tail[queue_id] = ticket_3;
            }
          }
          tick = tick + 1;
        }
        digest = mix(digest, finished);
        digest = mix(digest, waiting);
        desk = desk + 1;
      }
      return digest;
    }

    public static int Main() => Reconcile();
}
