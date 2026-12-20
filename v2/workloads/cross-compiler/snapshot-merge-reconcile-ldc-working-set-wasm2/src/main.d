module workload;
extern(C) void glorp_bulk_fill(void* dst, int value, size_t len);
extern(C) void glorp_bulk_copy(void* dst, const(void)* source, size_t len);

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Reconciles three ordered catalog replicas using revision precedence, deletion tombstones and streamed checksums.
private int[3072] keys;
private int[3072] clocks;
private int[3072] entries;
private int[3] heads;
extern(C) int benchmark() {
  int digest = 17;
  int shard = 0;
  while (shard < 32) {
    glorp_bulk_fill(&heads[0], 0, cast(size_t)(3 * 4));
    int replica = 0;
    while (replica < 3) {
      int key = 0;
      int index = 0;
      while (index < 1024) {
        key = key + (index * 29 + shard * 13 + replica * 7) % 4;
        int offset = replica * 1024 + index;
        keys[offset] = key;
        clocks[offset] = 1 + (key * 17 + index * 37 + shard * 13 + replica * 23) % 213;
        entries[offset] = (key * 13 + index * 19 + replica * 31) % 107;
        if ((key + replica * 7 + index) % 11 == 0) {
          entries[offset] = 0;
        }
        index = index + 1;
      }
      replica = replica + 1;
    }
    int pending = 1;
    while (pending > 0) {
      int key = 8192;
      replica = 0;
      while (replica < 3) {
        int cursor = heads[replica];
        if (cursor < 1024) {
          int offset = replica * 1024 + cursor;
          if (keys[offset] < key) {
            key = keys[offset];
          }
        }
        replica = replica + 1;
      }
      if (key == 8192) {
        pending = 0;
      } else {
        int winning_clock = 0;
        int winning_value = 0;
        replica = 0;
        while (replica < 3) {
          int cursor = heads[replica];
          int reading = 1;
          while (cursor < 1024 && reading > 0) {
            int offset = replica * 1024 + cursor;
            if (keys[offset] == key) {
              if (clocks[offset] >= winning_clock) {
                winning_clock = clocks[offset];
                winning_value = entries[offset];
              }
              cursor = cursor + 1;
            } else {
              reading = 0;
            }
          }
          heads[replica] = cursor;
          replica = replica + 1;
        }
        if (winning_value > 0) {
          digest = mix(digest, key);
          digest = mix(digest, winning_clock * 113 + winning_value);
        }
      }
    }
    digest = mix(digest, shard);
    shard = shard + 1;
  }
  return digest;
}
