module directory;

import ehash_types;
import bucket;

struct ExtendibleHash {
    uint global_depth;
    uint init_depth;
    uint* dir;
    BucketPool pool;
    ulong num_items;
    ulong total_splits;
    ulong total_doublings;
    ulong total_merges;
    ulong total_halvings;
    ulong hash_seed;
}

pragma(inline, true)
ulong ehashKey(const(ExtendibleHash)* eh, ulong key) nothrow @nogc {
    return XXH64(&key, ulong.sizeof, eh.hash_seed);
}

void ehashInit(ref ExtendibleHash eh, uint init_depth, ulong seed) nothrow @nogc {
    eh.init_depth = init_depth;
    eh.global_depth = init_depth;
    eh.hash_seed = seed;
    eh.num_items = 0;
    eh.total_splits = 0;
    eh.total_doublings = 0;
    eh.total_merges = 0;
    eh.total_halvings = 0;

    uint dir_len = 1u << init_depth;
    eh.dir = cast(uint*)glorp_malloc(cast(size_t)dir_len * uint.sizeof);
    poolInit(eh.pool, 64u);
    for (uint i = 0; i < dir_len; i++) {
        eh.dir[i] = poolAlloc(eh.pool, init_depth);
    }
}

private void doubleDirectory(ref ExtendibleHash eh) nothrow @nogc {
    uint old_len = 1u << eh.global_depth;
    uint new_len = old_len << 1u;
    uint* new_dir = cast(uint*)glorp_malloc(cast(size_t)new_len * uint.sizeof);
    memcpy(new_dir, eh.dir, cast(size_t)old_len * uint.sizeof);
    memcpy(new_dir + old_len, eh.dir, cast(size_t)old_len * uint.sizeof);
    glorp_free(eh.dir);
    eh.dir = new_dir;
    eh.global_depth++;
    eh.total_doublings++;
}

private void splitBucket(ref ExtendibleHash eh, uint dir_idx) nothrow @nogc {
    uint old_b_idx = eh.dir[dir_idx];
    uint d = eh.pool.pages[old_b_idx].local_depth;
    if (d == eh.global_depth) {
        doubleDirectory(eh);
    }

    uint new_d = d + 1u;
    uint new_b_idx = poolAlloc(eh.pool, new_d);
    Bucket4K* old_b = &eh.pool.pages[old_b_idx];
    Bucket4K* new_b = &eh.pool.pages[new_b_idx];

    /* Copy old bucket stack-locally and reset old_b */
    Bucket4K snapshot = *old_b;
    memset(&old_b.fp[0], 0, BUCKET_SLOTS);
    old_b.count = 0;
    old_b.local_depth = new_d;
    old_b.generation++;

    /* Update directory pointers sharing low d bits where bit d == 1 */
    uint dir_len = 1u << eh.global_depth;
    uint low_mask = (1u << d) - 1u;
    uint base = (dir_idx & low_mask) | (1u << d);
    uint step = 1u << new_d;
    for (uint j = base; j < dir_len; j += step) {
        eh.dir[j] = new_b_idx;
    }

    /* Redistribute entries using bit d of hash */
    for (uint i = 0; i < BUCKET_SLOTS; i++) {
        if (snapshot.fp[i] != 0) {
            ulong k = snapshot.keys[i];
            ulong h = ehashKey(&eh, k);
            Bucket4K* target = (((h >> d) & 1UL) != 0) ? new_b : old_b;
            bucketInsertRaw(target, snapshot.fp[i], k, snapshot.vals[i]);
        }
    }
    eh.total_splits++;
}

void ehashPut(ref ExtendibleHash eh, ulong key, ulong val) nothrow @nogc {
    ulong h = ehashKey(&eh, key);
    ubyte fp = fpFromHash(h);

    while (true) {
        uint mask = (1u << eh.global_depth) - 1u;
        uint dir_idx = cast(uint)(h & cast(ulong)mask);
        uint b_idx = eh.dir[dir_idx];
        Bucket4K* b = &eh.pool.pages[b_idx];

        int existing = bucketFindSlot(b, fp, key);
        if (existing >= 0) {
            b.vals[existing] = val;
            return;
        }
        if (b.count < BUCKET_SLOTS) {
            bucketInsertRaw(b, fp, key, val);
            eh.num_items++;
            return;
        }
        if (eh.global_depth >= 16u) {
            return;
        }
        splitBucket(eh, dir_idx);
    }
}

bool ehashGet(const(ExtendibleHash)* eh, ulong key, ref ulong out_val) nothrow @nogc {
    ulong h = ehashKey(eh, key);
    ubyte fp = fpFromHash(h);
    uint mask = (1u << eh.global_depth) - 1u;
    uint dir_idx = cast(uint)(h & cast(ulong)mask);
    const(Bucket4K)* b = &eh.pool.pages[eh.dir[dir_idx]];

    int slot = bucketFindSlot(b, fp, key);
    if (slot >= 0) {
        out_val = b.vals[slot];
        return true;
    }
    return false;
}

private void tryHalveDirectory(ref ExtendibleHash eh) nothrow @nogc {
    while (eh.global_depth > eh.init_depth) {
        uint half = 1u << (eh.global_depth - 1u);
        bool can_halve = true;
        for (uint i = 0; i < half; i++) {
            if (eh.dir[i] != eh.dir[i + half]) {
                can_halve = false;
                break;
            }
        }
        if (!can_halve) break;

        uint* new_dir = cast(uint*)glorp_malloc(cast(size_t)half * uint.sizeof);
        memcpy(new_dir, eh.dir, cast(size_t)half * uint.sizeof);
        glorp_free(eh.dir);
        eh.dir = new_dir;
        eh.global_depth--;
        eh.total_halvings++;
    }
}

bool ehashDel(ref ExtendibleHash eh, ulong key) nothrow @nogc {
    ulong h = ehashKey(&eh, key);
    ubyte fp = fpFromHash(h);
    uint mask = (1u << eh.global_depth) - 1u;
    uint dir_idx = cast(uint)(h & cast(ulong)mask);
    uint b_idx = eh.dir[dir_idx];
    Bucket4K* b = &eh.pool.pages[b_idx];

    int slot = bucketFindSlot(b, fp, key);
    if (slot < 0) return false;

    b.fp[slot] = 0;
    b.keys[slot] = 0;
    b.vals[slot] = 0;
    b.count--;
    eh.num_items--;

    /* Coalesce buddy buckets if combined occupancy is low */
    while (eh.pool.pages[b_idx].local_depth > eh.init_depth) {
        uint d = eh.pool.pages[b_idx].local_depth;
        uint buddy_dir = dir_idx ^ (1u << (d - 1u));
        uint buddy_idx = eh.dir[buddy_dir];
        if (buddy_idx == b_idx) break;

        Bucket4K* cur_b = &eh.pool.pages[b_idx];
        Bucket4K* bud_b = &eh.pool.pages[buddy_idx];
        if (bud_b.local_depth != d) break;
        if (cur_b.count + bud_b.count > BUCKET_SLOTS / 2u) break;

        /* Keep whichever pointer corresponds to bit (d-1) == 0 */
        uint keep_idx = ((dir_idx & (1u << (d - 1u))) == 0) ? b_idx : buddy_idx;
        uint drop_idx = (keep_idx == b_idx) ? buddy_idx : b_idx;
        Bucket4K* keep_b = &eh.pool.pages[keep_idx];
        Bucket4K* drop_b = &eh.pool.pages[drop_idx];

        for (uint i = 0; i < BUCKET_SLOTS; i++) {
            if (drop_b.fp[i] != 0) {
                bucketInsertRaw(keep_b, drop_b.fp[i], drop_b.keys[i], drop_b.vals[i]);
            }
        }
        keep_b.local_depth = d - 1u;

        uint dir_len = 1u << eh.global_depth;
        for (uint j = 0; j < dir_len; j++) {
            if (eh.dir[j] == drop_idx) {
                eh.dir[j] = keep_idx;
            }
        }
        poolFree(eh.pool, drop_idx);
        eh.total_merges++;
        b_idx = keep_idx;
        dir_idx &= ~(1u << (d - 1u));
    }

    tryHalveDirectory(eh);
    return true;
}

ulong ehashAuditDigest(const(ExtendibleHash)* eh) nothrow @nogc {
    uint dir_len = 1u << eh.global_depth;
    ulong acc = 0x517CC1B727220A95UL;
    ulong counted = 0;

    for (uint i = 0; i < dir_len; i++) {
        uint b_idx = eh.dir[i];
        const(Bucket4K)* b = &eh.pool.pages[b_idx];
        uint d = b.local_depth;
        /* Only visit canonical lowest directory index for this bucket */
        uint low_mask = (1u << d) - 1u;
        if (i == (i & low_mask)) {
            ulong b_xor = 0;
            for (uint s = 0; s < BUCKET_SLOTS; s++) {
                if (b.fp[s] != 0) {
                    ulong h = ehashKey(eh, b.keys[s]);
                    if ((cast(uint)h & low_mask) != i) {
                        return 0xDEAD0001UL;
                    }
                    counted++;
                    b_xor ^= fnv1a64(b.keys[s], b.vals[s]);
                }
            }
            acc = fnv1a64(acc, b_xor ^ (cast(ulong)d << 32) ^ b.count);
        }
    }
    if (counted != eh.num_items) {
        return 0xDEAD0002UL;
    }

    acc = fnv1a64(acc, eh.num_items);
    acc = fnv1a64(acc, eh.global_depth);
    acc = fnv1a64(acc, eh.total_splits);
    acc = fnv1a64(acc, eh.total_doublings);
    acc = fnv1a64(acc, eh.total_merges);
    acc = fnv1a64(acc, eh.total_halvings);
    return acc;
}
