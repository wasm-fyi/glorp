#ifndef EXN_TX_STORE_HPP
#define EXN_TX_STORE_HPP

#include <stdint.h>
#include <stddef.h>

extern "C" {
void glorp_heap_reset(void);
void *glorp_malloc(size_t size);
void glorp_free(void *ptr);
void eh_runtime_reset(void);
}

struct UnwindTelemetry {
  uint64_t trace_hash;
  uint32_t guards_entered;
  uint32_t guards_committed;
  uint32_t guards_rolled_back;
  uint32_t exn_destroyed;
  uint32_t catches_hit;
  uint32_t rethrows_hit;
};

struct UndoEntry {
  uint32_t key;
  int64_t prev_val;
  uint8_t prev_present;
};

struct TxKvStore {
  static constexpr uint32_t TABLE_CAP = 256;
  static constexpr uint32_t UNDO_CAP = 2048;

  uint32_t keys[TABLE_CAP];
  int64_t vals[TABLE_CAP];
  uint8_t present[TABLE_CAP];

  UndoEntry undo[UNDO_CAP];
  uint32_t undo_len;
  UnwindTelemetry *telem;

  void init(UnwindTelemetry *t);
  bool get(uint32_t key, int64_t &out) const;
  void put(uint32_t key, int64_t val);
  void erase(uint32_t key);
  void rollback_to(uint32_t target_len);
  uint64_t digest() const;
};

class JournalSavepoint {
  TxKvStore *store_;
  uint32_t mark_;
  uint32_t tag_;
  bool committed_;

public:
  JournalSavepoint(TxKvStore *s, uint32_t tag);
  ~JournalSavepoint();
  JournalSavepoint(const JournalSavepoint &) = delete;
  JournalSavepoint &operator=(const JournalSavepoint &) = delete;
  void commit();
};

class UnwindTraceGuard {
  UnwindTelemetry *telem_;
  uint32_t id_;
  int32_t *depth_;

public:
  UnwindTraceGuard(UnwindTelemetry *t, uint32_t id, int32_t *depth);
  ~UnwindTraceGuard();
  UnwindTraceGuard(const UnwindTraceGuard &) = delete;
  UnwindTraceGuard &operator=(const UnwindTraceGuard &) = delete;
};

#endif
