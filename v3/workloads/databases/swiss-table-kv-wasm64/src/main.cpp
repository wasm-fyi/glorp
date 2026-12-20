#include "swiss_table.hpp"

using namespace glorp_db;

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    SwissTable idx;
    idx.init(64);

    uint64_t rng = 0x243F6A8885A308D3ULL;
    uint64_t h = glorp_fnv1a64_init();

    constexpr uint32_t kInitialKeys = 6000;
    uint64_t* keys = static_cast<uint64_t*>(glorp_malloc(kInitialKeys * sizeof(uint64_t)));

    // 1. Bulk insert 6000 index records across multiple resizes
    for (uint32_t i = 0; i < kInitialKeys; ++i) {
        uint64_t k = glorp_splitmix64(&rng);
        keys[i] = k;
        IndexValue v{
            static_cast<uint64_t>(i) * 17ULL + 3ULL,
            static_cast<uint32_t>((k >> 12) & 0xFFFFu),
            static_cast<uint32_t>(k ^ 0xA5A55A5Au)
        };
        bool inserted = false;
        idx.insert_or_assign(k, v, &inserted);
        if (inserted) h = glorp_fnv1a64_u64(h, i);
    }

    // 2. Update 1500 existing keys in place
    for (uint32_t i = 0; i < 1500; ++i) {
        uint32_t slot = (i * 3u) % kInitialKeys;
        IndexValue v{
            static_cast<uint64_t>(slot) * 31ULL + 99ULL,
            static_cast<uint32_t>(i + 1000u),
            0xCAFEBABEu ^ i
        };
        bool inserted = true;
        idx.insert_or_assign(keys[slot], v, &inserted);
        h = glorp_fnv1a64_u64(h, inserted ? 1ULL : 0ULL);
    }

    // 3. Delete 2000 keys to create tombstones
    uint32_t erased_cnt = 0;
    for (uint32_t i = 0; i < 2000; ++i) {
        uint32_t slot = (i * 2u + 1u) % kInitialKeys;
        if (idx.erase(keys[slot])) {
            ++erased_cnt;
        }
    }
    h = glorp_fnv1a64_u64(h, erased_cnt);

    // 4. Re-insert 400 deleted keys + 1200 fresh keys (tests tombstone recycling)
    for (uint32_t i = 0; i < 400; ++i) {
        uint32_t slot = (i * 5u + 1u) % 4000u;
        IndexValue v{static_cast<uint64_t>(slot) + 77777ULL, i, 0x13572468u};
        bool inserted = false;
        idx.insert_or_assign(keys[slot], v, &inserted);
        h = glorp_fnv1a64_u64(h, inserted ? 1ULL : 2ULL);
    }
    for (uint32_t i = 0; i < 1200; ++i) {
        uint64_t k = glorp_splitmix64(&rng);
        IndexValue v{static_cast<uint64_t>(i) + 999999ULL, i + 50000u, 0x9E3779B9u};
        idx.insert_or_assign(k, v);
    }

    // 5. Probe 10,000 mixed hits and misses
    uint64_t hit_sum = 0;
    uint32_t miss_cnt = 0;
    for (uint32_t i = 0; i < 10000; ++i) {
        uint64_t qk = (i % 3 == 0)
            ? glorp_splitmix64(&rng)
            : keys[(i * 7u) % kInitialKeys];
        const IndexValue* found = idx.find(qk);
        if (found) {
            hit_sum += found->row_id ^ (static_cast<uint64_t>(found->page_no) << 16) ^ found->tag;
        } else {
            ++miss_cnt;
        }
    }

    h = glorp_fnv1a64_u64(h, idx.size());
    h = glorp_fnv1a64_u64(h, idx.capacity());
    h = glorp_fnv1a64_u64(h, hit_sum);
    h = glorp_fnv1a64_u64(h, miss_cnt);
    h = glorp_fnv1a64_u64(h, idx.digest_entries());
    return h;
}
