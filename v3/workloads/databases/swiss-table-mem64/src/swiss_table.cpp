#include "swiss_table.hpp"
#include "xxhash.h"
#include <string.h>

namespace swiss {

static inline uint64_t hash_key(uint64_t key) {
  return XXH64(&key, sizeof(key), 0x57155640ULL);
}

static inline size_t h1(uint64_t hash) {
  return static_cast<size_t>(hash >> 7);
}

static inline int8_t h2(uint64_t hash) {
  return static_cast<int8_t>(hash & 0x7F);
}

static inline size_t cap_to_max_growth(size_t cap) {
  // 7/8 max load factor (Abseil SwissTable standard)
  return cap - (cap >> 3);
}

static inline uint16_t group_match_h2(const int8_t *ctrl_ptr, int8_t target_h2) {
  v128_t c = wasm_v128_load(ctrl_ptr);
  v128_t t = wasm_i8x16_splat(target_h2);
  v128_t eq = wasm_i8x16_eq(c, t);
  return static_cast<uint16_t>(wasm_i8x16_bitmask(eq));
}

static inline uint16_t group_match_empty(const int8_t *ctrl_ptr) {
  v128_t c = wasm_v128_load(ctrl_ptr);
  v128_t e = wasm_i8x16_splat(kEmpty);
  return static_cast<uint16_t>(wasm_i8x16_bitmask(wasm_i8x16_eq(c, e)));
}

/**
 * Matches kEmpty (-128) or kDeleted (-2) using Wasm 3.0 relaxed_laneselect.
 * Full slots have h2 in [0..127] (>= 0); kSentinel is -1.
 */
static inline uint16_t group_match_empty_or_deleted(const int8_t *ctrl_ptr) {
  v128_t c = wasm_v128_load(ctrl_ptr);
  v128_t lt_sentinel = wasm_i8x16_lt(c, wasm_i8x16_splat(kSentinel));
  v128_t ones = wasm_i8x16_splat(-1);
  v128_t zeros = wasm_i8x16_splat(0);
  v128_t mask = wasm_i8x16_relaxed_laneselect(ones, zeros, lt_sentinel);
  return static_cast<uint16_t>(wasm_i8x16_bitmask(mask));
}

static inline void set_ctrl(RawTable &t, size_t idx, int8_t val) {
  t.ctrl[idx] = val;
  // Mirror first (kGroupWidth - 1) bytes directly past capacity for wraparound SIMD loads
  if (idx < kGroupWidth - 1) {
    t.ctrl[t.capacity + idx] = val;
  }
}

/**
 * Tail-recursive 16-way SwissTable group probe for lookup/erase.
 */
static int64_t find_probe_tail(
    const RawTable *t,
    uint64_t key,
    int8_t tag_h2,
    size_t offset,
    size_t step,
    uint64_t *probe_steps) {
  (*probe_steps)++;
  const size_t mask = t->capacity - 1;
  uint16_t hits = group_match_h2(t->ctrl + offset, tag_h2);
  while (hits != 0) {
    int bit = __builtin_ctz(static_cast<unsigned>(hits));
    size_t idx = (offset + static_cast<size_t>(bit)) & mask;
    if (t->slots[idx].key == key) {
      return static_cast<int64_t>(idx);
    }
    hits &= static_cast<uint16_t>(hits - 1);
  }

  uint16_t empties = group_match_empty(t->ctrl + offset);
  if (empties != 0) {
    return -1;
  }

  size_t next_off = (offset + step) & mask;
  __attribute__((musttail)) return find_probe_tail(
      t, key, tag_h2, next_off, step + kGroupWidth, probe_steps);
}

/**
 * Tail-recursive 16-way SwissTable group probe for insertion slot selection.
 */
static size_t find_insert_slot_tail(
    const RawTable *t,
    size_t offset,
    size_t step,
    uint64_t *probe_steps) {
  (*probe_steps)++;
  uint16_t avail = group_match_empty_or_deleted(t->ctrl + offset);
  if (avail != 0) {
    int bit = __builtin_ctz(static_cast<unsigned>(avail));
    return (offset + static_cast<size_t>(bit)) & (t->capacity - 1);
  }
  size_t next_off = (offset + step) & (t->capacity - 1);
  __attribute__((musttail)) return find_insert_slot_tail(
      t, next_off, step + kGroupWidth, probe_steps);
}

RawTable SwissTableMem64::alloc_table(size_t cap) {
  RawTable t{};
  t.capacity = cap;
  t.size = 0;
  t.growth_left = cap_to_max_growth(cap);
  t.migrate_cursor = 0;
  // Allocate ctrl + sentinel + mirror bytes + aligned slots in memory64 arena
  t.ctrl = static_cast<int8_t *>(glorp_malloc(cap + kGroupWidth));
  t.slots = static_cast<KvSlot *>(glorp_malloc(cap * sizeof(KvSlot)));
  memset(t.ctrl, static_cast<uint8_t>(kEmpty), cap + kGroupWidth);
  return t;
}

void SwissTableMem64::free_table(RawTable &t) {
  if (t.ctrl) {
    glorp_free(t.ctrl);
    t.ctrl = nullptr;
  }
  if (t.slots) {
    glorp_free(t.slots);
    t.slots = nullptr;
  }
  t.capacity = 0;
  t.size = 0;
}

void SwissTableMem64::init(size_t initial_cap) {
  migrating_ = false;
  resize_count_ = 0;
  inc_migrate_steps_ = 0;
  probe_steps_ = 0;
  old_ = RawTable{};
  primary_ = alloc_table(initial_cap);
}

void SwissTableMem64::insert_direct(RawTable &t, uint64_t key, uint64_t val, uint64_t hash) {
  size_t start = h1(hash) & (t.capacity - 1);
  size_t slot = find_insert_slot_tail(&t, start, kGroupWidth, &probe_steps_);
  if (t.ctrl[slot] == kEmpty) {
    t.growth_left--;
  }
  set_ctrl(t, slot, h2(hash));
  t.slots[slot].key = key;
  t.slots[slot].val = val;
  t.size++;
}

void SwissTableMem64::start_rehash(size_t new_cap) {
  // Drain any previous incremental resize before starting a new one
  if (migrating_) {
    advance_incremental_migration(old_.capacity);
  }
  old_ = primary_;
  old_.migrate_cursor = 0;
  primary_ = alloc_table(new_cap);
  migrating_ = true;
  resize_count_++;
  // Eagerly migrate an initial chunk
  advance_incremental_migration(64);
}

void SwissTableMem64::advance_incremental_migration(size_t budget) {
  if (!migrating_) return;
  size_t moved = 0;
  while (old_.migrate_cursor < old_.capacity && moved < budget) {
    size_t i = old_.migrate_cursor++;
    if (old_.ctrl[i] >= 0) {
      uint64_t k = old_.slots[i].key;
      uint64_t v = old_.slots[i].val;
      insert_direct(primary_, k, v, hash_key(k));
      set_ctrl(old_, i, kEmpty);
      old_.size--;
    }
    moved++;
    inc_migrate_steps_++;
  }
  if (old_.migrate_cursor >= old_.capacity) {
    free_table(old_);
    migrating_ = false;
  }
}

bool SwissTableMem64::insert(uint64_t key, uint64_t val) {
  if (migrating_) {
    advance_incremental_migration(16);
  }

  uint64_t h = hash_key(key);
  int8_t tag = h2(h);

  // Check if key exists in primary_
  int64_t p_hit = find_probe_tail(
      &primary_, key, tag, h1(h) & (primary_.capacity - 1), kGroupWidth, &probe_steps_);
  if (p_hit >= 0) {
    primary_.slots[p_hit].val = val;
    return false;
  }

  // If migrating, also check old_ and move on hit
  if (migrating_) {
    int64_t o_hit = find_probe_tail(
        &old_, key, tag, h1(h) & (old_.capacity - 1), kGroupWidth, &probe_steps_);
    if (o_hit >= 0) {
      set_ctrl(old_, static_cast<size_t>(o_hit), kDeleted);
      old_.size--;
      insert_direct(primary_, key, val, h);
      return false;
    }
  }

  if (primary_.growth_left == 0) {
    size_t target_cap = (primary_.size >= (primary_.capacity >> 1))
                            ? (primary_.capacity << 1)
                            : primary_.capacity;
    start_rehash(target_cap);
  }

  insert_direct(primary_, key, val, h);
  return true;
}

bool SwissTableMem64::find(uint64_t key, uint64_t &out_val) {
  if (migrating_) {
    advance_incremental_migration(8);
  }
  uint64_t h = hash_key(key);
  int8_t tag = h2(h);

  int64_t p_hit = find_probe_tail(
      &primary_, key, tag, h1(h) & (primary_.capacity - 1), kGroupWidth, &probe_steps_);
  if (p_hit >= 0) {
    out_val = primary_.slots[p_hit].val;
    return true;
  }
  if (migrating_) {
    int64_t o_hit = find_probe_tail(
        &old_, key, tag, h1(h) & (old_.capacity - 1), kGroupWidth, &probe_steps_);
    if (o_hit >= 0) {
      out_val = old_.slots[o_hit].val;
      return true;
    }
  }
  return false;
}

bool SwissTableMem64::erase(uint64_t key) {
  if (migrating_) {
    advance_incremental_migration(8);
  }
  uint64_t h = hash_key(key);
  int8_t tag = h2(h);

  int64_t p_hit = find_probe_tail(
      &primary_, key, tag, h1(h) & (primary_.capacity - 1), kGroupWidth, &probe_steps_);
  if (p_hit >= 0) {
    size_t idx = static_cast<size_t>(p_hit);
    set_ctrl(primary_, idx, kDeleted);
    primary_.size--;
    return true;
  }

  if (migrating_) {
    int64_t o_hit = find_probe_tail(
        &old_, key, tag, h1(h) & (old_.capacity - 1), kGroupWidth, &probe_steps_);
    if (o_hit >= 0) {
      set_ctrl(old_, static_cast<size_t>(o_hit), kDeleted);
      old_.size--;
      return true;
    }
  }
  return false;
}

size_t SwissTableMem64::size() const {
  return primary_.size + (migrating_ ? old_.size : 0);
}

} // namespace swiss
