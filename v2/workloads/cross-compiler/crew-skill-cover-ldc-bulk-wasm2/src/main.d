module workload;
extern(C) void glorp_bulk_fill(void* dst, int value, size_t len);
extern(C) void glorp_bulk_copy(void* dst, const(void)* source, size_t len);

// Fold benchmark outputs in the same order as the independent model.
private int mix(int digest, int value) {
  return (digest * 31 + value) % 16777213;
}

// Finds minimum-cost maintenance crews for required skill masks using snapshot dynamic programming.
private int[512] optimal;
private int[512] next_cost;
private int[512] merged_map;
extern(C) int benchmark() {
  int digest = 17;
  int project = 0;
  while (project < 48) {
    int subset = 0;
    while (subset < 512) {
      optimal[subset] = 20000;
      subset = subset + 1;
    }
    optimal[0] = 0;
    int worker = 0;
    while (worker < 57) {
      int skills = (worker * 53 + project * 31 + (worker / 11) * 173) % 512;
      int charge = 31 + (worker * 71 + project * 13 + (worker / 5) * 19) % 877;
      glorp_bulk_copy(&next_cost[0], &optimal[0], cast(size_t)(512 * 4));
      subset = 512;
      merged_map[0] = skills;
      int stride = 1;
      while (stride < 512) {
        int added = 0;
        if ((skills / stride) % 2 == 0) {
          added = stride;
        }
        subset = 0;
        while (subset < stride) {
          merged_map[subset + stride] = merged_map[subset] + added;
          subset = subset + 1;
        }
        stride = stride * 2;
      }
      subset = 0;
      while (subset < 512) {
        int merged = merged_map[subset];
        int quote = optimal[subset] + charge;
        if (quote < next_cost[merged]) {
          next_cost[merged] = quote;
        }
        subset = subset + 1;
      }
      glorp_bulk_copy(&optimal[0], &next_cost[0], cast(size_t)(512 * 4));
      subset = 512;
      worker = worker + 1;
    }
    int bit = 1;
    while (bit < 512) {
      subset = 0;
      while (subset < 512) {
        if ((subset / bit) % 2 == 0) {
          int bigger = subset + bit;
          if (optimal[bigger] < optimal[subset]) {
            optimal[subset] = optimal[bigger];
          }
        }
        subset = subset + 1;
      }
      bit = bit * 2;
    }
    subset = 0;
    while (subset < 512) {
      digest = mix(digest, optimal[subset]);
      subset = subset + 1;
    }
    project = project + 1;
  }
  return digest;
}
