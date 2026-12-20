import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Simulates priority-ordered processing with time-sliced service, arrivals, and aging promotion.
  private static final int[] queue_head = new int[8];
  private static final int[] queue_tail = new int[8];
  private static final int[] remaining = new int[8193];
  private static final int[] arrival = new int[8193];
  private static final int[] next_ticket = new int[8193];
  private static final int[] promoted = new int[8193];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int desk = 0;
    while (desk < 34) {
      int queue_id = 0;
      while (queue_id < 8) {
        queue_head[queue_id] = 0;
        queue_tail[queue_id] = 0;
        queue_id = queue_id + 1;
      }
      int next_id = 1;
      int tick = 0;
      int finished = 0;
      int waiting = 0;
      while (tick < 4880) {
        if ((tick * 19 + desk * 17) % 13 < 4) {
          int ticket = next_id;
          next_id = next_id + 1;
          queue_id = (ticket * 71 + (ticket / 17) * 53 + desk * 31) % 8;
          remaining[ticket] = 1 + (ticket * 43 + desk * 17) % 13;
          arrival[ticket] = tick;
          promoted[ticket] = 0;
          next_ticket[ticket] = 0;
          if (queue_head[queue_id] == 0) {
            queue_head[queue_id] = ticket;
          } else {
            int tail_pos = queue_tail[queue_id];
            next_ticket[tail_pos] = ticket;
          }
          queue_tail[queue_id] = ticket;
        }
        queue_id = 7;
        while (queue_id > 0) {
          int ticket = queue_head[queue_id];
          if (ticket > 0 && tick - arrival[ticket] > 240 - 17 * queue_id) {
            queue_head[queue_id] = next_ticket[ticket];
            if (queue_head[queue_id] == 0) {
              queue_tail[queue_id] = 0;
            }
            next_ticket[ticket] = 0;
            promoted[ticket] = promoted[ticket] + 1;
            int faster = queue_id - 1;
            if (queue_head[faster] == 0) {
              queue_head[faster] = ticket;
            } else {
              int tail_pos = queue_tail[faster];
              next_ticket[tail_pos] = ticket;
            }
            queue_tail[faster] = ticket;
          }
          queue_id = queue_id - 1;
        }
        queue_id = 0;
        int scheduled = 0;
        while (queue_id < 8 && scheduled == 0) {
          if (queue_head[queue_id] != 0) {
            scheduled = queue_id + 1;
          }
          queue_id = queue_id + 1;
        }
        if (scheduled > 0) {
          queue_id = scheduled - 1;
          int ticket = queue_head[queue_id];
          remaining[ticket] = remaining[ticket] - 1;
          queue_head[queue_id] = next_ticket[ticket];
          if (queue_head[queue_id] == 0) {
            queue_tail[queue_id] = 0;
          }
          if (remaining[ticket] == 0) {
            finished = finished + 1;
            waiting = waiting + tick - arrival[ticket];
            digest = mix(digest, ticket);
            digest = mix(digest, promoted[ticket]);
          } else {
            next_ticket[ticket] = 0;
            if (queue_head[queue_id] == 0) {
              queue_head[queue_id] = ticket;
            } else {
              int tail_pos = queue_tail[queue_id];
              next_ticket[tail_pos] = ticket;
            }
            queue_tail[queue_id] = ticket;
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
}
