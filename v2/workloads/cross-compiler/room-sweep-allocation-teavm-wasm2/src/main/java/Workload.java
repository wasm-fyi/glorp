import org.teavm.interop.Export;

public final class Workload {
  public static void main(String[] args) {}

  // Fold benchmark outputs in the same order as the independent model.
  private static int mix(int digest, int value) {
    return (digest * 31 + value) % 16777213;
  }

  // Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
  private static final int[] active_heap = new int[2048];
  private static final int[] start_heads = new int[720];
  private static final int[] event_links = new int[2048];
  private static final int[] release_times = new int[2048];
  @Export(name = "benchmark")
  public static int benchmark() {
    int digest = 17;
    int day = 0;
    while (day < 24) {
      int minute = 0;
      while (minute < 720) {
        start_heads[minute] = 0;
        minute = minute + 1;
      }
      int event_id = 1;
      while (event_id < 2048) {
        int start = (event_id * 101 + (event_id % 17) * day * 13) % 720;
        if (event_id % 5 < 2) {
          start = 220 + event_id % 96;
        }
        event_links[event_id] = start_heads[start];
        start_heads[start] = event_id;
        release_times[event_id] = start + 5 + (event_id * 19 + day * 11) % 125;
        event_id = event_id + 1;
      }
      int used = 0;
      int peak = 0;
      minute = 0;
      while (minute < 720) {
        int removing = 1;
        while (removing > 0) {
          if (used == 0) {
            removing = 0;
          } else if (active_heap[0] > minute) {
            removing = 0;
          } else {
            used = used - 1;
            int replacement = active_heap[used];
            int slot = 0;
            int fixing = 1;
            while (fixing > 0) {
              int child = 2 * slot + 1;
              if (child >= used) {
                fixing = 0;
              } else {
                if (child + 1 < used) {
                  if (active_heap[child + 1] < active_heap[child]) {
                    child = child + 1;
                  }
                }
                if (active_heap[child] >= replacement) {
                  fixing = 0;
                } else {
                  active_heap[slot] = active_heap[child];
                  slot = child;
                }
              }
            }
            active_heap[slot] = replacement;
          }
        }
        event_id = start_heads[minute];
        while (event_id > 0) {
          int release = release_times[event_id];
          int slot = used;
          int fixing = 1;
          while (slot > 0 && fixing > 0) {
            int parent = (slot - 1) / 2;
            if (active_heap[parent] <= release) {
              fixing = 0;
            } else {
              active_heap[slot] = active_heap[parent];
              slot = parent;
            }
          }
          active_heap[slot] = release;
          used = used + 1;
          if (used > peak) {
            peak = used;
          }
          event_id = event_links[event_id];
        }
        digest = mix(digest, used);
        minute = minute + 1;
      }
      digest = mix(digest, peak);
      day = day + 1;
    }
    return digest;
  }
}
