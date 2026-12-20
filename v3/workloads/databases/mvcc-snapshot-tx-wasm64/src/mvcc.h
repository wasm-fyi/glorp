#ifndef MVCC_H
#define MVCC_H

#include <stdint.h>
#include <stddef.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

#define MVCC_TX_INF        0xFFFFFFFFu
#define MVCC_MAX_KEYS      256u
#define MVCC_MAX_TX        512u
#define MVCC_BITSET_WORDS  (MVCC_MAX_TX / 64u)
#define MVCC_MAX_CONC_TX   32u
#define MVCC_MAX_UNDO      64u
#define MVCC_POOL_VERSIONS 2048u

enum {
    MVCC_TX_UNUSED    = 0,
    MVCC_TX_ACTIVE    = 1,
    MVCC_TX_COMMITTED = 2,
    MVCC_TX_ABORTED   = 3
};

enum {
    MVCC_VER_TOMBSTONE = 1u << 0
};

typedef struct MvccVersion {
    uint32_t tx_begin;
    uint32_t tx_end;
    uint32_t next_idx;   /* Index into version pool, or MVCC_TX_INF if null */
    uint32_t key;
    int64_t  value;
    uint8_t  flags;
} MvccVersion;

typedef struct MvccSnapshot {
    uint32_t self_tx;
    uint32_t xmin;
    uint32_t xmax;
    uint64_t active_bits[MVCC_BITSET_WORDS]; /* relative to xmin */
} MvccSnapshot;

typedef struct MvccUndoEntry {
    uint32_t key;
    uint32_t new_ver_idx;
    uint32_t old_head_idx;
    uint32_t prev_tx_end;
} MvccUndoEntry;

typedef struct MvccTx {
    uint32_t      tx_id;
    uint8_t       active;
    MvccSnapshot  snap;
    uint32_t      undo_count;
    MvccUndoEntry undo[MVCC_MAX_UNDO];
} MvccTx;

typedef struct MvccStats {
    uint64_t tx_started;
    uint64_t tx_committed;
    uint64_t tx_aborted;
    uint64_t write_conflicts;
    uint64_t reads_ok;
    uint64_t reads_miss;
    uint64_t versions_alloc;
    uint64_t versions_reclaimed;
    uint64_t aborted_reclaimed;
    uint64_t gc_runs;
} MvccStats;

typedef struct MvccEngine {
    uint32_t    next_tx_id;
    uint32_t    commit_watermark;
    uint32_t    head_idx[MVCC_MAX_KEYS];
    uint8_t     tx_state[MVCC_MAX_TX];
    uint64_t    active_bitset[MVCC_BITSET_WORDS]; /* indexed by tx_id % MVCC_MAX_TX */
    MvccTx      tx_slots[MVCC_MAX_CONC_TX];
    MvccVersion *pool;
    uint32_t    free_head;
    uint32_t    live_versions;
    MvccStats   stats;
} MvccEngine;

MvccEngine *mvcc_create(void);
void        mvcc_destroy(MvccEngine *eng);

int32_t     mvcc_begin_tx(MvccEngine *eng);
bool        mvcc_commit_tx(MvccEngine *eng, int32_t slot);
bool        mvcc_abort_tx(MvccEngine *eng, int32_t slot);

bool        mvcc_read(MvccEngine *eng, int32_t slot, uint32_t key, int64_t *out_val);
bool        mvcc_write(MvccEngine *eng, int32_t slot, uint32_t key, int64_t value);
bool        mvcc_delete(MvccEngine *eng, int32_t slot, uint32_t key);

uint32_t    mvcc_oldest_active_xmin(const MvccEngine *eng);
uint32_t    mvcc_gc_collect(MvccEngine *eng);

#ifdef __cplusplus
}
#endif

#endif /* MVCC_H */
