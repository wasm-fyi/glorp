module tl2;

@nogc nothrow:

extern(C) void* memcpy(void* dst, const(void)* src, size_t n);
extern(C) void* memset(void* dst, int c, size_t n);

enum uint NUM_WORDS = 512;
enum uint NUM_STRIPES = 128;
enum uint MAX_READ_SET = 32;
enum uint MAX_WRITE_SET = 16;
enum uint NUM_WORKERS = 8;

enum ulong LOCK_BIT = 1UL << 63;
enum ulong VER_MASK = (1UL << 56) - 1UL;
enum ulong OWNER_SHIFT = 56;
enum ulong OWNER_MASK = 0x7FUL << OWNER_SHIFT;

struct ReadEntry {
    ushort word_idx;
    ulong obs_ver;
}

struct WriteEntry {
    ushort word_idx;
    ushort stripe;
    ulong val;
}

struct TxContext {
    uint tid;
    ulong rv;
    ulong wv;
    uint read_len;
    uint write_len;
    ReadEntry[MAX_READ_SET] read_set;
    WriteEntry[MAX_WRITE_SET] write_set;
    uint commits;
    uint aborts;
    uint ro_commits;
    bool active;
}

struct StmSystem {
    ulong gv_clock;
    ulong[NUM_WORDS] mem;
    ulong[NUM_WORDS] snapshot;
    ulong[NUM_STRIPES] locks;
    TxContext[NUM_WORKERS] workers;
}

pragma(inline, true)
ushort word_stripe(ushort word_idx) {
    return cast(ushort)((cast(uint)word_idx * 2654435761U >> 25) & (NUM_STRIPES - 1));
}

void stm_init(StmSystem* stm) {
    stm.gv_clock = 2;
    memset(stm.locks.ptr, 0, NUM_STRIPES * ulong.sizeof);
    for (uint i = 0; i < NUM_WORDS; i++) {
        stm.mem[i] = 1000UL + cast(ulong)((i * 13) & 63);
    }
    // Bulk-memory copy initial baseline snapshot
    memcpy(stm.snapshot.ptr, stm.mem.ptr, NUM_WORDS * ulong.sizeof);

    for (uint t = 0; t < NUM_WORKERS; t++) {
        stm.workers[t].tid = t;
        stm.workers[t].read_len = 0;
        stm.workers[t].write_len = 0;
        stm.workers[t].commits = 0;
        stm.workers[t].aborts = 0;
        stm.workers[t].ro_commits = 0;
        stm.workers[t].active = false;
    }
}

void tx_begin(StmSystem* stm, TxContext* tx) {
    tx.rv = stm.gv_clock;
    tx.wv = 0;
    tx.read_len = 0;
    tx.write_len = 0;
    tx.active = true;
}

bool tx_read(StmSystem* stm, TxContext* tx, ushort word_idx, ulong* out_val) {
    // 1. Read-your-own-writes lookup
    for (uint i = tx.write_len; i > 0; i--) {
        if (tx.write_set[i - 1].word_idx == word_idx) {
            *out_val = tx.write_set[i - 1].val;
            return true;
        }
    }

    ushort st = word_stripe(word_idx);
    ulong pre = stm.locks[st];
    if ((pre & LOCK_BIT) != 0 || (pre & VER_MASK) > tx.rv) {
        tx.aborts += 1;
        tx.active = false;
        return false;
    }

    ulong val = stm.mem[word_idx];
    ulong post = stm.locks[st];
    if (post != pre) {
        tx.aborts += 1;
        tx.active = false;
        return false;
    }

    if (tx.read_len >= MAX_READ_SET) {
        tx.aborts += 1;
        tx.active = false;
        return false;
    }
    tx.read_set[tx.read_len++] = ReadEntry(word_idx, pre & VER_MASK);
    *out_val = val;
    return true;
}

bool tx_write(TxContext* tx, ushort word_idx, ulong val) {
    for (uint i = 0; i < tx.write_len; i++) {
        if (tx.write_set[i].word_idx == word_idx) {
            tx.write_set[i].val = val;
            return true;
        }
    }
    if (tx.write_len >= MAX_WRITE_SET) {
        tx.aborts += 1;
        tx.active = false;
        return false;
    }
    tx.write_set[tx.write_len++] = WriteEntry(word_idx, word_stripe(word_idx), val);
    return true;
}

private void release_acquired(StmSystem* stm, const(ushort)* stripes, uint count, ulong new_ver, bool update_ver) {
    for (uint i = 0; i < count; i++) {
        ushort st = stripes[i];
        if (update_ver) {
            stm.locks[st] = new_ver & VER_MASK;
        } else {
            stm.locks[st] &= ~ (LOCK_BIT | OWNER_MASK);
        }
    }
}

bool tx_commit(StmSystem* stm, TxContext* tx) {
    if (!tx.active) return false;

    // Read-only transaction fast path
    if (tx.write_len == 0) {
        tx.ro_commits += 1;
        tx.commits += 1;
        tx.active = false;
        return true;
    }

    // Collect & sort unique lock stripes to prevent deadlocks
    ushort[MAX_WRITE_SET] lock_order = void;
    uint lock_cnt = 0;
    for (uint i = 0; i < tx.write_len; i++) {
        ushort st = tx.write_set[i].stripe;
        bool seen = false;
        for (uint j = 0; j < lock_cnt; j++) {
            if (lock_order[j] == st) {
                seen = true;
                break;
            }
        }
        if (!seen) {
            lock_order[lock_cnt++] = st;
        }
    }
    for (uint i = 1; i < lock_cnt; i++) {
        ushort key = lock_order[i];
        uint j = i;
        while (j > 0 && lock_order[j - 1] > key) {
            lock_order[j] = lock_order[j - 1];
            j -= 1;
        }
        lock_order[j] = key;
    }

    // Phase 1: Acquire write locks
    ulong owner_tag = LOCK_BIT | (cast(ulong)(tx.tid & 0x7F) << OWNER_SHIFT);
    uint acquired = 0;
    for (uint i = 0; i < lock_cnt; i++) {
        ushort st = lock_order[i];
        ulong cur = stm.locks[st];
        if ((cur & LOCK_BIT) != 0) {
            release_acquired(stm, lock_order.ptr, acquired, 0, false);
            tx.aborts += 1;
            tx.active = false;
            return false;
        }
        stm.locks[st] = (cur & VER_MASK) | owner_tag;
        acquired += 1;
    }

    // Phase 2: Increment global version clock
    stm.gv_clock += 1;
    tx.wv = stm.gv_clock;

    // Phase 3: Validate read set
    for (uint i = 0; i < tx.read_len; i++) {
        ushort widx = tx.read_set[i].word_idx;
        ushort st = word_stripe(widx);
        ulong cur = stm.locks[st];
        if ((cur & LOCK_BIT) != 0) {
            // Only valid if we ourselves hold this lock stripe
            uint holder = cast(uint)((cur & OWNER_MASK) >> OWNER_SHIFT);
            if (holder != tx.tid) {
                release_acquired(stm, lock_order.ptr, acquired, 0, false);
                tx.aborts += 1;
                tx.active = false;
                return false;
            }
        }
        if ((cur & VER_MASK) > tx.rv) {
            release_acquired(stm, lock_order.ptr, acquired, 0, false);
            tx.aborts += 1;
            tx.active = false;
            return false;
        }
    }

    // Phase 4: Commit write set to shared memory & release locks with wv
    for (uint i = 0; i < tx.write_len; i++) {
        stm.mem[tx.write_set[i].word_idx] = tx.write_set[i].val;
    }
    release_acquired(stm, lock_order.ptr, acquired, tx.wv, true);
    tx.commits += 1;
    tx.active = false;
    return true;
}
