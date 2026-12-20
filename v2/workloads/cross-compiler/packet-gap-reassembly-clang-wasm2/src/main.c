// Fold benchmark outputs in the same order as the independent model.
static int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Reassembles overlapping out-of-order byte ranges with contiguous delivery and duplicate tracking.
static int received[4096];
static int payload_bytes[4096];
static int burst_order[256];
__attribute__((noinline)) static void reset_working_set(void) {
    __builtin_memset(received, 0, sizeof(received));
    __builtin_memset(payload_bytes, 0, sizeof(payload_bytes));
}

int benchmark(void) {
  int digest = 17;
  int stream_id = 0;
  while (stream_id < 32) {
    reset_working_set();
    int pos = 4096;
    int item = 0;
    while (item < 256) {
      burst_order[item] = (73 * item + stream_id * 31) % 256;
      item = item + 1;
    }
    item = 0;
    int delivered = 0;
    int duplicates = 0;
    while (item < 256) {
      int fragment = burst_order[item];
      int base = fragment * 16;
      int size = 16 + (fragment * 17 + stream_id * 13) % 27;
      if (base + size > 4096) {
        size = 4096 - base;
      }
      int local_pos = 0;
      while (local_pos < size) {
        pos = base + local_pos;
        if (received[pos] == 1) {
          duplicates = duplicates + 1;
        } else {
          received[pos] = 1;
          payload_bytes[pos] = (pos * 193 + (pos / 19) * 173 + stream_id * 13) % 251;
        }
        local_pos = local_pos + 1;
      }
      int open_stream = 1;
      int flushed = 0;
      while (delivered < 4096 && open_stream > 0) {
        if (received[delivered] == 1) {
          digest = mix(digest, payload_bytes[delivered]);
          delivered = delivered + 1;
          flushed = flushed + 1;
        } else {
          open_stream = 0;
        }
      }
      digest = mix(digest, flushed);
      item = item + 1;
    }
    digest = mix(digest, delivered);
    digest = mix(digest, duplicates);
    stream_id = stream_id + 1;
  }
  return digest;
}
