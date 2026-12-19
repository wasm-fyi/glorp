#include "tx_store.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void TxKvStore::init(UnwindTelemetry *t) {
  telem = t;
  undo_len = 0;
  for (uint32_t i = 0; i < TABLE_CAP; i++) {
    keys[i] = 0;
    vals[i] = 0;
    present[i] = 0;
  }
}

static inline uint32_t slot_hash(uint32_t k) {
  return (k * 2654435761u) & (TxKvStore::TABLE_CAP - 1u);
}

bool TxKvStore::get(uint32_t key, int64_t &out) const {
  uint32_t idx = slot_hash(key);
  for (uint32_t step = 0; step < TABLE_CAP; step++) {
    uint32_t pos = (idx + step) & (TABLE_CAP - 1u);
    if (present[pos] == 0) return false;
    if (present[pos] == 1 && keys[pos] == key) {
      out = vals[pos];
      return true;
    }
  }
  return false;
}

void TxKvStore::put(uint32_t key, int64_t val) {
  uint32_t idx = slot_hash(key);
  uint32_t first_tomb = TABLE_CAP;
  for (uint32_t step = 0; step < TABLE_CAP; step++) {
    uint32_t pos = (idx + step) & (TABLE_CAP - 1u);
    if (present[pos] == 0) {
      uint32_t dst = (first_tomb < TABLE_CAP) ? first_tomb : pos;
      if (undo_len < UNDO_CAP) {
        undo[undo_len++] = UndoEntry{key, 0, 0};
      }
      keys[dst] = key;
      vals[dst] = val;
      present[dst] = 1;
      return;
    }
    if (present[pos] == 2 && first_tomb == TABLE_CAP) {
      first_tomb = pos;
    } else if (present[pos] == 1 && keys[pos] == key) {
      if (undo_len < UNDO_CAP) {
        undo[undo_len++] = UndoEntry{key, vals[pos], 1};
      }
      vals[pos] = val;
      return;
    }
  }
}

void TxKvStore::erase(uint32_t key) {
  uint32_t idx = slot_hash(key);
  for (uint32_t step = 0; step < TABLE_CAP; step++) {
    uint32_t pos = (idx + step) & (TABLE_CAP - 1u);
    if (present[pos] == 0) return;
    if (present[pos] == 1 && keys[pos] == key) {
      if (undo_len < UNDO_CAP) {
        undo[undo_len++] = UndoEntry{key, vals[pos], 1};
      }
      present[pos] = 2;
      vals[pos] = 0;
      return;
    }
  }
}

void TxKvStore::rollback_to(uint32_t target_len) {
  while (undo_len > target_len) {
    UndoEntry e = undo[--undo_len];
    uint32_t idx = slot_hash(e.key);
    for (uint32_t step = 0; step < TABLE_CAP; step++) {
      uint32_t pos = (idx + step) & (TABLE_CAP - 1u);
      if (present[pos] == 0) break;
      if (present[pos] == 1 && keys[pos] == e.key) {
        if (e.prev_present == 0) {
          present[pos] = 2;
          vals[pos] = 0;
        } else {
          vals[pos] = e.prev_val;
        }
        break;
      }
      if (e.prev_present == 1 && present[pos] == 2 && keys[pos] == e.key) {
        present[pos] = 1;
        vals[pos] = e.prev_val;
        break;
      }
    }
  }
}

uint64_t TxKvStore::digest() const {
  uint64_t h = glorp_fnv1a64_init();
  for (uint32_t i = 0; i < TABLE_CAP; i++) {
    if (present[i] == 1) {
      h = glorp_fnv1a64_u64(h, keys[i]);
      h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(vals[i]));
    }
  }
  return h ^ XXH64(vals, sizeof(vals), undo_len);
}

JournalSavepoint::JournalSavepoint(TxKvStore *s, uint32_t tag)
    : store_(s), mark_(s->undo_len), tag_(tag), committed_(false) {
  store_->telem->guards_entered++;
  store_->telem->trace_hash = glorp_fnv1a64_u64(store_->telem->trace_hash, 0x100000ULL | tag_);
}

JournalSavepoint::~JournalSavepoint() {
  if (!committed_) {
    store_->rollback_to(mark_);
    store_->telem->guards_rolled_back++;
    store_->telem->trace_hash = glorp_fnv1a64_u64(store_->telem->trace_hash, 0x200000ULL | tag_);
  } else {
    store_->telem->guards_committed++;
    store_->telem->trace_hash = glorp_fnv1a64_u64(store_->telem->trace_hash, 0x300000ULL | tag_);
  }
}

void JournalSavepoint::commit() {
  committed_ = true;
}

UnwindTraceGuard::UnwindTraceGuard(UnwindTelemetry *t, uint32_t id, int32_t *depth)
    : telem_(t), id_(id), depth_(depth) {
  telem_->guards_entered++;
  if (depth_) (*depth_)++;
  telem_->trace_hash = glorp_fnv1a64_u64(telem_->trace_hash, 0x400000ULL | id_);
}

UnwindTraceGuard::~UnwindTraceGuard() {
  if (depth_) (*depth_)--;
  telem_->trace_hash = glorp_fnv1a64_u64(telem_->trace_hash, 0x500000ULL | id_);
}
