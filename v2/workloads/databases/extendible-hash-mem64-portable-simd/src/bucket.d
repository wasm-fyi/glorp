module bucket;

import ehash_types;

struct BucketPool {
    Bucket4K* pages;
    uint* next_free;
    uint used;
    uint cap;
    uint free_head;
    uint next_id;
}

void poolInit(ref BucketPool pool, uint init_cap) nothrow @nogc {
    pool.cap = init_cap;
    pool.used = 0;
    pool.free_head = INVALID_BUCKET;
    pool.next_id = 1u;
    pool.pages = cast(Bucket4K*)glorp_malloc(cast(size_t)init_cap * Bucket4K.sizeof);
    pool.next_free = cast(uint*)glorp_malloc(cast(size_t)init_cap * uint.sizeof);
}

uint poolAlloc(ref BucketPool pool, uint local_depth) nothrow @nogc {
    uint idx;
    if (pool.free_head != INVALID_BUCKET) {
        idx = pool.free_head;
        pool.free_head = pool.next_free[idx];
    } else {
        if (pool.used == pool.cap) {
            uint new_cap = pool.cap * 2u;
            pool.pages = cast(Bucket4K*)glorp_realloc(pool.pages, cast(size_t)new_cap * Bucket4K.sizeof);
            pool.next_free = cast(uint*)glorp_realloc(pool.next_free, cast(size_t)new_cap * uint.sizeof);
            pool.cap = new_cap;
        }
        idx = pool.used++;
    }
    Bucket4K* b = &pool.pages[idx];
    memset(&b.fp[0], 0, BUCKET_SLOTS);
    b.local_depth = local_depth;
    b.count = 0;
    b.bucket_id = pool.next_id++;
    b.generation++;
    return idx;
}

void poolFree(ref BucketPool pool, uint idx) nothrow @nogc {
    pool.pages[idx].count = 0;
    pool.next_free[idx] = pool.free_head;
    pool.free_head = idx;
}

pragma(inline, true)
ubyte fpFromHash(ulong h) nothrow @nogc {
    ubyte f = cast(ubyte)(h >> 56);
    return f == 0 ? 1 : f;
}

int bucketFindSlot(const(Bucket4K)* b, ubyte fp, ulong key) nothrow @nogc {
    /* Scan fingerprint vector in 16-byte chunks so LLVM emits SIMD128 compares */
    for (uint base = 0; base < BUCKET_SLOTS; base += 16u) {
        uint hit_mask = 0;
        for (uint lane = 0; lane < 16u; lane++) {
            if (b.fp[base + lane] == fp) {
                hit_mask |= (1u << lane);
            }
        }
        while (hit_mask != 0) {
            uint lane = 0;
            uint m = hit_mask;
            while ((m & 1u) == 0) {
                m >>= 1u;
                lane++;
            }
            uint slot = base + lane;
            if (b.keys[slot] == key) {
                return cast(int)slot;
            }
            hit_mask &= ~(1u << lane);
        }
    }
    return -1;
}

bool bucketInsertRaw(Bucket4K* b, ubyte fp, ulong key, ulong val) nothrow @nogc {
    if (b.count >= BUCKET_SLOTS) return false;
    for (uint i = 0; i < BUCKET_SLOTS; i++) {
        if (b.fp[i] == 0) {
            b.fp[i] = fp;
            b.keys[i] = key;
            b.vals[i] = val;
            b.count++;
            return true;
        }
    }
    return false;
}
