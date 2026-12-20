// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Locates shortest keyword-multiset windows in classified document blocks with streaming frequency updates.
static int terms[2048];
static int required[64];
static int seen[64];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(required, 0, sizeof(required));
    __builtin_memset(seen, 0, sizeof(seen));
}

int benchmark(void) {
  int digest = 17;
  int volume = 0;
  while (volume < 26) {
    int pos = 0;
    while (pos < 2048) {
      terms[pos] = (pos * 23 + (pos / 11) * 73 + volume * 19 + (pos / 91) * volume) % 64;
      pos = pos + 1;
    }
    int request = 0;
    while (request < 80) {
      reset_working_set();
      int term = 64;
      int remaining = 5 + request % 11;
      int size = remaining;
      int keyword = 0;
      while (keyword < size) {
        term = (request * 137 + keyword * 71 + (keyword / 3) * 31 + volume * 97) % 64;
        required[term] = required[term] + 1;
        keyword = keyword + 1;
      }
      int left = 0;
      int right = 0;
      int best = 2049;
      int earliest = 2048;
      while (right < 2048) {
        term = terms[right];
        if (seen[term] < required[term]) {
          remaining = remaining - 1;
        }
        seen[term] = seen[term] + 1;
        while (remaining == 0) {
          int length = right - left + 1;
          if (length < best) {
            best = length;
            earliest = left;
          }
          term = terms[left];
          seen[term] = seen[term] - 1;
          if (seen[term] < required[term]) {
            remaining = remaining + 1;
          }
          left = left + 1;
        }
        right = right + 1;
      }
      digest = mix(digest, earliest);
      digest = mix(digest, best);
      request = request + 1;
    }
    volume = volume + 1;
  }
  return digest;
}
