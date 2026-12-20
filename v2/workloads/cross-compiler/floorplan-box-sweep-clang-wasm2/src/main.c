// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Counts intersecting service zones in building plans with bucketed start events and an active box set.
static int head_at[256];
static int next_box[1025];
static int right_edge[1025];
static int top_edge[1025];
static int bottom_edge[1025];
static int active_box[1025];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(head_at, 0, sizeof(head_at));
}

int benchmark(void) {
  int digest = 17;
  int floor_id = 0;
  while (floor_id < 24) {
    reset_working_set();
    int x = 256;
    int box = 1;
    while (box <= 1024) {
      x = ((box * 37 + floor_id * 43) + (box / 13) * 17) % 256;
      int y = (box * 79 + floor_id * 11 + (box % 17) * 7) % 512;
      right_edge[box] = x + 2 + (box * 13 + floor_id) % 35;
      bottom_edge[box] = y;
      top_edge[box] = y + 2 + (box * 11 + floor_id * 17) % 50;
      next_box[box] = head_at[x];
      head_at[x] = box;
      box = box + 1;
    }
    int active_count = 0;
    x = 0;
    while (x < 256) {
      int old = 0;
      int kept = 0;
      while (old < active_count) {
        box = active_box[old];
        if (right_edge[box] > x) {
          active_box[kept] = box;
          kept = kept + 1;
        }
        old = old + 1;
      }
      active_count = kept;
      box = head_at[x];
      while (box > 0) {
        int overlaps = 0;
        int covered = 0;
        int i = 0;
        while (i < active_count) {
          int other = active_box[i];
          int y_lo = bottom_edge[box];
          int y_hi = top_edge[box];
          if (bottom_edge[other] > y_lo) {
            y_lo = bottom_edge[other];
          }
          if (top_edge[other] < y_hi) {
            y_hi = top_edge[other];
          }
          if (y_lo < y_hi) {
            overlaps = overlaps + 1;
            int right = right_edge[box];
            if (right_edge[other] < right) {
              right = right_edge[other];
            }
            covered = covered + (right - x) * (y_hi - y_lo);
          }
          i = i + 1;
        }
        digest = mix(digest, overlaps);
        digest = mix(digest, covered);
        active_box[active_count] = box;
        active_count = active_count + 1;
        box = next_box[box];
      }
      x = x + 1;
    }
    floor_id = floor_id + 1;
  }
  return digest;
}
