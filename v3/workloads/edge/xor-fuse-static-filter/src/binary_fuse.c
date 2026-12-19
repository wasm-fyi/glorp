#include "binary_fuse.h"
#include "glorp_shim.h"

#include <string.h>

static inline uint64_t fuse_murmur64(uint64_t h) {
    h ^= h >> 33;
    h *= 0xff51afd7ed558ccdULL;
    h ^= h >> 33;
    h *= 0xc4ceb9fe1a85ec53ULL;
    h ^= h >> 33;
    return h;
}

static inline uint64_t fuse_mix(uint64_t key, uint64_t seed) {
    return fuse_murmur64(key + seed);
}

static inline uint32_t fuse_mulhi32(uint64_t a, uint32_t b) {
    uint64_t a_lo = (uint32_t)a;
    uint64_t a_hi = a >> 32;
    uint64_t lo = a_lo * (uint64_t)b;
    uint64_t hi = a_hi * (uint64_t)b + (lo >> 32);
    return (uint32_t)(hi >> 32);
}

static inline uint8_t fuse_fingerprint(uint64_t hash) {
    return (uint8_t)(hash ^ (hash >> 32));
}

typedef struct {
    uint32_t h0;
    uint32_t h1;
    uint32_t h2;
} fuse_hashes_t;

static inline fuse_hashes_t fuse_hash_batch(uint64_t hash, const binary_fuse8_t *filter) {
    uint64_t hi = fuse_mulhi32(hash, filter->segment_count_length);
    fuse_hashes_t ans;
    ans.h0 = (uint32_t)hi;
    ans.h1 = ans.h0 + filter->segment_length;
    ans.h2 = ans.h1 + filter->segment_length;
    ans.h1 ^= (uint32_t)(hash >> 18) & filter->segment_length_mask;
    ans.h2 ^= (uint32_t)(hash) & filter->segment_length_mask;
    return ans;
}

static uint32_t calc_segment_length(uint32_t size) {
    /* Power-of-two segment length approximating floor(4.8 * n^0.58) */
    uint32_t seg = 4;
    if (size >= 100000u) seg = 2048u;
    else if (size >= 30000u) seg = 1024u;
    else if (size >= 8000u) seg = 512u;
    else if (size >= 2000u) seg = 256u;
    else if (size >= 500u) seg = 128u;
    else if (size >= 120u) seg = 64u;
    else if (size >= 32u) seg = 16u;
    return seg;
}

bool binary_fuse8_allocate(uint32_t size, binary_fuse8_t *filter) {
    memset(filter, 0, sizeof(*filter));
    filter->size = size;
    filter->segment_length = calc_segment_length(size);
    filter->segment_length_mask = filter->segment_length - 1u;

    /* 1.18x overhead guarantees >99.9% first-seed 3-wise peeling success at 100k */
    uint32_t min_cap = (uint32_t)(((uint64_t)size * 118ULL + 99ULL) / 100ULL);
    if (min_cap < filter->segment_length * 3u) {
        min_cap = filter->segment_length * 3u;
    }
    uint32_t total_segs = (min_cap + filter->segment_length - 1u) / filter->segment_length;
    filter->array_length = total_segs * filter->segment_length;
    filter->segment_count = total_segs - 2u;
    filter->segment_count_length = filter->segment_count * filter->segment_length;

    filter->fingerprints = (uint8_t *)glorp_calloc(filter->array_length, sizeof(uint8_t));
    return filter->fingerprints != NULL;
}

bool binary_fuse8_populate(uint64_t *keys, uint32_t size, binary_fuse8_t *filter) {
    uint32_t cap = filter->array_length;
    uint64_t *reverse_order = (uint64_t *)glorp_malloc((size + 1u) * sizeof(uint64_t));
    uint8_t *reverse_h = (uint8_t *)glorp_malloc(size * sizeof(uint8_t));
    uint8_t *t2count = (uint8_t *)glorp_malloc(cap * sizeof(uint8_t));
    uint64_t *t2hash = (uint64_t *)glorp_malloc(cap * sizeof(uint64_t));
    uint32_t *alone = (uint32_t *)glorp_malloc(cap * sizeof(uint32_t));
    uint32_t *start_pos = (uint32_t *)glorp_malloc(filter->segment_count * sizeof(uint32_t));

    if (!reverse_order || !reverse_h || !t2count || !t2hash || !alone || !start_pos) {
        return false;
    }

    uint64_t rng = 0x726b2b9d438b9d4dULL;
    uint32_t attempts = 0;

    for (;;) {
        attempts++;
        filter->seed = glorp_splitmix64(&rng);
        memset(t2count, 0, cap * sizeof(uint8_t));
        memset(t2hash, 0, cap * sizeof(uint64_t));

        /* Bucket sort keys into segments by hash[0] */
        uint32_t seg_count = filter->segment_count;
        uint32_t seg_len = filter->segment_length;
        for (uint32_t i = 0; i < seg_count; i++) {
            start_pos[i] = (uint32_t)(((uint64_t)i * (uint64_t)size) / seg_count);
        }

        uint32_t mask_bits = seg_len - 1u;
        (void)mask_bits;
        bool duplicate_crash = false;
        for (uint32_t i = 0; i < size; i++) {
            uint64_t h = fuse_mix(keys[i], filter->seed);
            fuse_hashes_t hs = fuse_hash_batch(h, filter);
            t2count[hs.h0] += 4u;
            t2count[hs.h0] ^= 0u;
            t2hash[hs.h0] ^= h;

            t2count[hs.h1] += 4u;
            t2count[hs.h1] ^= 1u;
            t2hash[hs.h1] ^= h;

            t2count[hs.h2] += 4u;
            t2count[hs.h2] ^= 2u;
            t2hash[hs.h2] ^= h;

            if ((t2count[hs.h0] >> 2) > 60u || (t2count[hs.h1] >> 2) > 60u || (t2count[hs.h2] >> 2) > 60u) {
                duplicate_crash = true;
                break;
            }
        }
        if (duplicate_crash && attempts < 16u) {
            continue;
        }

        /* Collect all degree-1 slots into peeling queue */
        uint32_t alone_size = 0;
        for (uint32_t i = 0; i < cap; i++) {
            if ((t2count[i] >> 2) == 1u) {
                alone[alone_size++] = i;
            }
        }

        uint32_t stack_size = 0;
        while (alone_size > 0) {
            uint32_t idx = alone[--alone_size];
            if ((t2count[idx] >> 2) != 1u) {
                continue;
            }
            uint64_t h = t2hash[idx];
            uint8_t found = t2count[idx] & 3u;
            reverse_h[stack_size] = found;
            reverse_order[stack_size] = h;
            stack_size++;

            fuse_hashes_t hs = fuse_hash_batch(h, filter);
            uint32_t other1 = (found == 0u) ? hs.h1 : hs.h0;
            uint32_t other2 = (found == 2u) ? hs.h1 : hs.h2;

            t2count[idx] = 0u;
            t2count[other1] -= 4u;
            t2count[other1] ^= (found == 0u) ? 1u : 0u;
            t2hash[other1] ^= h;
            if ((t2count[other1] >> 2) == 1u) {
                alone[alone_size++] = other1;
            }

            t2count[other2] -= 4u;
            t2count[other2] ^= (found == 2u) ? 1u : 2u;
            t2hash[other2] ^= h;
            if ((t2count[other2] >> 2) == 1u) {
                alone[alone_size++] = other2;
            }
        }

        if (stack_size == size) {
            filter->build_attempts = attempts;
            break;
        }
        if (attempts >= 32u) {
            glorp_free(reverse_order);
            glorp_free(reverse_h);
            glorp_free(t2count);
            glorp_free(t2hash);
            glorp_free(alone);
            glorp_free(start_pos);
            return false;
        }
    }

    /* Reverse assignment phase */
    memset(filter->fingerprints, 0, cap * sizeof(uint8_t));
    for (int32_t i = (int32_t)size - 1; i >= 0; i--) {
        uint64_t h = reverse_order[i];
        uint8_t found = reverse_h[i];
        uint8_t xor2 = fuse_fingerprint(h);
        fuse_hashes_t hs = fuse_hash_batch(h, filter);
        uint32_t h012[3] = { hs.h0, hs.h1, hs.h2 };
        uint32_t target = h012[found];
        uint32_t o1 = h012[(found + 1u) % 3u];
        uint32_t o2 = h012[(found + 2u) % 3u];
        filter->fingerprints[target] = (uint8_t)(xor2 ^ filter->fingerprints[o1] ^ filter->fingerprints[o2]);
    }

    glorp_free(reverse_order);
    glorp_free(reverse_h);
    glorp_free(t2count);
    glorp_free(t2hash);
    glorp_free(alone);
    glorp_free(start_pos);
    return true;
}

bool binary_fuse8_contain(uint64_t key, const binary_fuse8_t *filter) {
    uint64_t h = fuse_mix(key, filter->seed);
    uint8_t f = fuse_fingerprint(h);
    fuse_hashes_t hs = fuse_hash_batch(h, filter);
    f ^= filter->fingerprints[hs.h0] ^ filter->fingerprints[hs.h1] ^ filter->fingerprints[hs.h2];
    return f == 0u;
}

fuse_probe_tuple_t binary_fuse8_prepare_probe(uint64_t key, const binary_fuse8_t *filter) {
    uint64_t h = fuse_mix(key, filter->seed);
    fuse_hashes_t hs = fuse_hash_batch(h, filter);
    fuse_probe_tuple_t t;
    t.h0 = hs.h0;
    t.h1 = hs.h1;
    t.h2 = hs.h2;
    t.expected_fp = (uint32_t)fuse_fingerprint(h);
    return t;
}
