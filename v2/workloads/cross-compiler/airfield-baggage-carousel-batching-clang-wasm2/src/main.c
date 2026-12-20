// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Assigns transit baggage to neighboring carousels using bounded lot capacity and inter-terminal exchange.
static int bags[85];
static int exchanges[85];
static int failures[85];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(bags, 0, sizeof(bags));
    __builtin_memset(exchanges, 0, sizeof(exchanges));
    __builtin_memset(failures, 0, sizeof(failures));
}

int benchmark(void) {
  int digest = 17;
  int schedule = 0;
  while (schedule < 31) {
    reset_working_set();
    int line_id = 0;
    int flight = 0;
    while (flight < 1910) {
      line_id = (17 * flight + 5 * (flight / 13) + schedule * 11) % 85;
      int candidate = (line_id + 23) % 85;
      int load_size = 7 + (flight * 31 + schedule * 13) % 147;
      if (bags[line_id] + load_size > 161 && bags[candidate] + load_size <= 161) {
        exchanges[line_id] = exchanges[line_id] + load_size;
        line_id = candidate;
      }
      if (bags[line_id] + load_size > 161) {
        failures[line_id] = failures[line_id] + load_size;
      } else {
        bags[line_id] = bags[line_id] + load_size;
      }
      if (flight % 3 == 2) {
        int exit_line = (31 * flight + schedule) % 85;
        bags[exit_line] = bags[exit_line] / 3;
      }
      flight = flight + 1;
    }
    line_id = 0;
    while (line_id < 85) {
      digest = mix(digest, bags[line_id] + 3 * exchanges[line_id] + 11 * failures[line_id]);
      line_id = line_id + 1;
    }
    schedule = schedule + 1;
  }
  return digest;
}
