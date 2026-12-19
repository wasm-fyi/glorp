#include "swiss_table.hpp"
#include "xxhash.h"

static inline uint64_t make_key(uint64_t i) {
  uint64_t z = (i + 1ULL) * 0x9E3779B97F4A7C15ULL;
  return (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
}

extern "C" uint64_t benchmark(void) {
  glorp_heap_reset();

  swiss::SwissTableMem64 tbl;
  tbl.init(64);

  // Phase 1: Insert 16,384 keys -> exercises incremental resize across 64..32768
  for (uint64_t i = 0; i < 16384; i++) {
    uint64_t k = make_key(i);
    uint64_t v = (i * 0x517CC1B727220A95ULL) ^ 0xCAFEBABE12345678ULL;
    tbl.insert(k, v);
  }

  // Phase 2: Interleaved lookups + overwrites while incremental resize runs
  uint64_t found_xor = 0;
  for (uint64_t i = 0; i < 16384; i++) {
    uint64_t k = make_key(i);
    uint64_t v = 0;
    if (!tbl.find(k, v)) __builtin_trap();
    found_xor ^= v;
    if ((i & 3) == 0) {
      tbl.insert(k, v ^ 0x0F0F0F0F0F0F0F0FULL);
    }
  }

  // Phase 3: Delete 50% of keys (odd indices -> creates tombstones & triggers migration)
  for (uint64_t i = 1; i < 16384; i += 2) {
    if (!tbl.erase(make_key(i))) __builtin_trap();
  }

  // Phase 4: Re-insert 4,096 new keys reusing deleted tombstone slots
  for (uint64_t i = 16384; i < 20480; i++) {
    uint64_t k = make_key(i);
    uint64_t v = i * 0x94D049BB133111EBULL;
    tbl.insert(k, v);
  }

  // Phase 5: Exhaustive verification of present & absent keys
  uint64_t digest_acc[4] = {0, 0, 0, 0};
  for (uint64_t i = 0; i < 20480; i++) {
    uint64_t k = make_key(i);
    uint64_t v = 0;
    bool present = tbl.find(k, v);
    bool should_exist = (i >= 16384) || ((i & 1) == 0);
    if (present != should_exist) __builtin_trap();
    if (present) {
      digest_acc[i & 3] ^= (v + k);
    }
  }

  uint64_t h = XXH64(digest_acc, sizeof(digest_acc), 0x57155640ULL);
  h = glorp_fnv1a64_u64(h, found_xor);
  h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(tbl.size()));
  h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(tbl.capacity()));
  h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(tbl.resize_count()));
  h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(tbl.incremental_steps()));
  h = glorp_fnv1a64_u64(h, tbl.probe_steps());
  return h;
}
