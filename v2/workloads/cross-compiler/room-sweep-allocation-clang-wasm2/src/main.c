// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Assigns rooms to recurring meeting intervals using start-time buckets and a binary heap of release times.
static int active_heap[2048];
static int start_heads[720];
static int event_links[2048];
static int release_times[2048];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(start_heads, 0, sizeof(start_heads));
}

int benchmark(void) {
  int digest = 17;
  int day = 0;
  while (day < 24) {
    reset_working_set();
    int minute = 720;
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
