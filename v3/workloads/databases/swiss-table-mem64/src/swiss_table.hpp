#pragma once
#include <stddef.h>
#include <stdint.h>
#include <wasm_simd128.h>

#include "glorp_shim.h"

namespace swiss {

static constexpr int8_t kEmpty = -128;    // 0x80
static constexpr int8_t kDeleted = -2;    // 0xFE
static constexpr int8_t kSentinel = -1;   // 0xFF
static constexpr size_t kGroupWidth = 16;

struct KvSlot {
  uint64_t key;
  uint64_t val;
};

struct RawTable {
  int8_t *ctrl;
  KvSlot *slots;
  size_t capacity;       // power of 2
  size_t size;
  size_t growth_left;
  size_t migrate_cursor; // for incremental rehash
};

class SwissTableMem64 {
public:
  void init(size_t initial_cap);
  bool insert(uint64_t key, uint64_t val);
  bool find(uint64_t key, uint64_t &out_val);
  bool erase(uint64_t key);

  size_t size() const;
  size_t capacity() const { return primary_.capacity; }
  uint32_t resize_count() const { return resize_count_; }
  uint32_t incremental_steps() const { return inc_migrate_steps_; }
  uint64_t probe_steps() const { return probe_steps_; }

private:
  RawTable primary_{};
  RawTable old_{};
  bool migrating_ = false;
  uint32_t resize_count_ = 0;
  uint32_t inc_migrate_steps_ = 0;
  uint64_t probe_steps_ = 0;

  static RawTable alloc_table(size_t cap);
  static void free_table(RawTable &t);
  void start_rehash(size_t new_cap);
  void advance_incremental_migration(size_t budget);
  void insert_direct(RawTable &t, uint64_t key, uint64_t val, uint64_t hash);
};

} // namespace swiss
