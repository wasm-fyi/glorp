#ifndef CALVIN_H
#define CALVIN_H

#include <stdint.h>
#include <stdbool.h>
#include "glorp_shim.h"

#define NUM_PARTITIONS   4
#define NUM_RECORDS      1024
#define EPOCH_BATCH_SIZE 256
#define MAX_TX_LOCKS     6
#define LOCK_BUCKETS     256
#define BUCKET_WAYS      4
#define MAX_LOCK_REQS    2048

typedef enum {
    LOCK_NONE = 0,
    LOCK_S    = 1,
    LOCK_X    = 2
} LockMode;

typedef enum {
    TX_TRANSFER    = 0,
    TX_RMW_MULTI   = 1,
    TX_READ_AUDIT  = 2
} TxType;

typedef enum {
    TX_PENDING = 0,
    TX_READY   = 1,
    TX_DONE    = 2
} TxStatus;

typedef struct {
    int64_t  balance;
    uint64_t version;
    uint32_t last_tx_seq;
    uint32_t flags;
} DbRecord;

typedef struct {
    uint32_t key;
    LockMode mode;
} LockKeyReq;

typedef struct {
    uint32_t seq_id;
    TxType   type;
    uint32_t num_locks;
    LockKeyReq locks[MAX_TX_LOCKS];
    uint32_t src_key;
    uint32_t dst_key;
    int64_t  arg0;
    uint32_t waits;
    TxStatus status;
    int64_t  audit_sum;
} TxEntry;

typedef struct {
    uint32_t tx_idx;
    uint32_t bucket_slot;
    uint16_t key_idx;
    uint8_t  mode;
    uint8_t  granted;
    int32_t  next;
    int32_t  prev;
} LockReqNode;

typedef struct {
    uint32_t keys[BUCKET_WAYS];
    int32_t  heads[BUCKET_WAYS];
    int32_t  tails[BUCKET_WAYS];
    uint8_t  occupied;
    uint8_t  pad[3];
} LockBucket;

typedef struct {
    LockBucket  buckets[LOCK_BUCKETS];
    LockReqNode reqs[MAX_LOCK_REQS];
    uint32_t    req_count;
    uint32_t    shared_coalesced;
    uint32_t    exclusive_blocks;
    uint32_t    simd_probes;
} DeterministicLockTable;

typedef struct {
    DbRecord records[NUM_RECORDS];
    uint64_t total_tx_executed;
    uint64_t total_aborts_avoided;
    uint64_t audit_digest;
    uint32_t max_oll_depth;
} CalvinDb;

void lock_table_reset(DeterministicLockTable *lt);
void lock_table_enqueue_batch(DeterministicLockTable *lt, TxEntry *batch, uint32_t count);
void lock_table_release_tx(DeterministicLockTable *lt, TxEntry *batch, uint32_t tx_idx,
                           uint32_t *ready_queue, uint32_t *ready_tail);

void calvin_db_init(CalvinDb *db, uint64_t seed);
void calvin_generate_epoch(uint32_t epoch_id, TxEntry *batch, uint32_t count, uint64_t *rng);
void calvin_run_epoch(CalvinDb *db, DeterministicLockTable *lt, TxEntry *batch,
                      uint32_t count, bool reverse_dispatch);
uint64_t calvin_db_digest(const CalvinDb *db);
int64_t  calvin_db_total_balance(const CalvinDb *db);

#endif
