module workload;
extern(C) void glorp_bulk_fill(void* dst, int value, size_t len);
extern(C) void glorp_bulk_copy(void* dst, const(void)* source, size_t len);

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Merges independently sorted log runs with a stable tournament tree and aggregates equal timestamp buckets.
private int[4096] run_key;
private int[4096] run_amount;
private int[16] cursors;
private int[32] winners;
extern(C) int benchmark() {
  int digest = 17;
  int day = 0;
  while (day < 24) {
    glorp_bulk_fill(&cursors[0], 0, cast(size_t)(16 * 4));
    int run_id = 0;
    while (run_id < 16) {
      int timestamp = (run_id * 19 + day * 13) % 59;
      int index = 0;
      while (index < 256) {
        timestamp = timestamp + (run_id * 37 + index * 97 + day * 71 + (index / 19) * 13) % 9;
        int offset = run_id * 256 + index;
        run_key[offset] = timestamp;
        run_amount[offset] = (run_id * 19 + index * 23 + day * 17) % 101 + 1;
        index = index + 1;
      }
      winners[16 + run_id] = run_id;
      run_id = run_id + 1;
    }
    int node_id = 15;
    while (node_id > 0) {
      int left = winners[2 * node_id];
      int right = winners[2 * node_id + 1];
      int candidate = right;
      if (run_key[256 * left] <= run_key[256 * right]) {
        candidate = left;
      }
      winners[node_id] = candidate;
      node_id = node_id - 1;
    }
    int last_key = 16384;
    int quantity = 0;
    int input_count = 0;
    while (input_count < 4096) {
      run_id = winners[1];
      int cursor = cursors[run_id];
      int offset = run_id * 256 + cursor;
      int key = run_key[offset];
      if (key != last_key) {
        if (quantity > 0) {
          digest = mix(digest, last_key);
          digest = mix(digest, quantity);
        }
        last_key = key;
        quantity = 0;
      }
      quantity = quantity + run_amount[offset];
      digest = mix(digest, run_id);
      cursors[run_id] = cursor + 1;
      node_id = (16 + run_id) / 2;
      while (node_id > 0) {
        int left = winners[2 * node_id];
        int right = winners[2 * node_id + 1];
        int left_key = 16384;
        int right_key = 16384;
        int front = cursors[left];
        if (front < 256) {
          left_key = run_key[256 * left + front];
        }
        front = cursors[right];
        if (front < 256) {
          right_key = run_key[256 * right + front];
        }
        int candidate = right;
        if (left_key <= right_key) {
          candidate = left;
        }
        winners[node_id] = candidate;
        node_id = node_id / 2;
      }
      input_count = input_count + 1;
    }
    digest = mix(digest, last_key);
    digest = mix(digest, quantity);
    day = day + 1;
  }
  return digest;
}
