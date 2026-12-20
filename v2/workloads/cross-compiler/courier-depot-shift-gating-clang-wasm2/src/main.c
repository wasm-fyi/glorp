// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Smooths per-depot dispatch demand under volume windows, short retry queues and hysteretic staffing limits.
static int accepted[64];
static int waits[64];
static int active_staff[64];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(accepted, 0, sizeof(accepted));
    __builtin_memset(waits, 0, sizeof(waits));
    __builtin_memset(active_staff, 0, sizeof(active_staff));
}

int benchmark(void) {
  int digest = 17;
  int cycle = 0;
  while (cycle < 33) {
    reset_working_set();
    int depot = 0;
    int minute = 0;
    while (minute < 360) {
      depot = 0;
      while (depot < 64) {
        int inbound = (31 * depot + 29 * minute + (minute / 17) * cycle) % 91;
        int waiting = waits[depot] + inbound;
        if (waiting > 81 && active_staff[depot] < 6) {
          active_staff[depot] = active_staff[depot] + 1;
        } else if (waiting < 29 && active_staff[depot] > 0) {
          active_staff[depot] = active_staff[depot] - 1;
        }
        int shipped = 14 + active_staff[depot] * 6 + depot % 11;
        if (shipped > waiting) {
          shipped = waiting;
        }
        waits[depot] = waiting - shipped;
        if (waits[depot] > 137) {
          waits[depot] = 137;
        }
        accepted[depot] = accepted[depot] + shipped;
        depot = depot + 1;
      }
      minute = minute + 1;
    }
    depot = 0;
    while (depot < 64) {
      digest = mix(digest, accepted[depot] + 91 * waits[depot] + active_staff[depot]);
      depot = depot + 1;
    }
    cycle = cycle + 1;
  }
  return digest;
}
