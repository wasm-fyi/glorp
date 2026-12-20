// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Joins observations across timestamp streams with a sliding keyed window and independent value sums.
static int timestamps[3072];
static int codes[3072];
static int amounts[3072];
static int active[96];
static int total_value[96];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(active, 0, sizeof(active));
    __builtin_memset(total_value, 0, sizeof(total_value));
}

int benchmark(void) {
  int digest = 17;
  int scenario = 0;
  while (scenario < 35) {
    reset_working_set();
    int key = 96;
    int sensor_time = 0;
    int item = 0;
    while (item < 3072) {
      sensor_time = sensor_time + (item * 17 + scenario * 23 + (item / 19) * 31) % 9;
      timestamps[item] = sensor_time;
      codes[item] = (item * 119 + scenario * 61 + (item / 13) * 31) % 96;
      amounts[item] = 2 + (item * 97 + scenario * 23) % 193;
      item = item + 1;
    }
    int lower = 0;
    int upper = 0;
    int query_time = 0;
    int query_id = 0;
    while (query_id < 2048) {
      query_time = query_time + (query_id * 29 + scenario * 47 + (query_id / 17) * 13) % 13;
      int until = query_time + 15;
      int after = query_time - 35;
      int adding = 1;
      while (upper < 3072 && adding > 0) {
        if (timestamps[upper] <= until) {
          key = codes[upper];
          active[key] = active[key] + 1;
          total_value[key] = total_value[key] + amounts[upper];
          upper = upper + 1;
        } else {
          adding = 0;
        }
      }
      int removing = 1;
      while (lower < upper && removing > 0) {
        if (timestamps[lower] < after) {
          key = codes[lower];
          active[key] = active[key] - 1;
          total_value[key] = total_value[key] - amounts[lower];
          lower = lower + 1;
        } else {
          removing = 0;
        }
      }
      key = (query_id * 71 + (query_id / 9) * 41 + scenario * 131) % 96;
      digest = mix(digest, active[key]);
      digest = mix(digest, total_value[key]);
      query_id = query_id + 1;
    }
    scenario = scenario + 1;
  }
  return digest;
}
