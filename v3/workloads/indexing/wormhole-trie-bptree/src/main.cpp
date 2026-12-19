#include "wormhole.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static uint16_t gen_hierarchical_key(uint32_t id, uint64_t *rng, uint8_t *buf) {
    static const char *prefixes[8] = {
        "/api/v3/index/", "/var/log/wasm/", "/usr/lib/llvm/", "/db/shard/00/",
        "/net/http2/hdr/", "/opt/simd/vec/", "/tmp/cache/gc/", "/sys/mem64/pg/"
    };
    const char *pref = prefixes[id & 7u];
    uint16_t pos = 0;
    while (pref[pos] != '\0') {
        buf[pos] = (uint8_t)pref[pos];
        pos++;
    }
    uint64_t r = glorp_splitmix64(rng);
    // Append sub-bucket & hex-encoded unique identifier
    buf[pos++] = (uint8_t)('a' + ((id >> 3) & 15u));
    buf[pos++] = (uint8_t)('a' + ((r >> 4) & 7u));
    buf[pos++] = '/';
    uint32_t v = id ^ (uint32_t)(r & 0xFFu);
    for (int d = 5; d >= 0; d--) {
        uint8_t nib = (uint8_t)((v >> (d * 4)) & 0xFu);
        buf[pos++] = (uint8_t)(nib < 10 ? ('0' + nib) : ('a' + nib - 10));
    }
    // Deterministic suffix based on id so every id maps to a unique key
    buf[pos++] = ':';
    buf[pos++] = (uint8_t)('0' + ((id / 1000u) % 10u));
    buf[pos++] = (uint8_t)('0' + ((id / 100u) % 10u));
    buf[pos++] = (uint8_t)('0' + ((id / 10u) % 10u));
    buf[pos++] = (uint8_t)('0' + (id % 10u));
    return pos;
}

extern "C" uint64_t benchmark() {
    glorp_heap_reset();

    WormholeIndex idx;
    idx.init();

    const uint32_t N_KEYS = 2048;
    uint8_t (*keys)[WORM_MAX_KEY] = (uint8_t (*)[WORM_MAX_KEY])glorp_malloc(N_KEYS * WORM_MAX_KEY);
    uint16_t *klens = (uint16_t *)glorp_malloc(N_KEYS * sizeof(uint16_t));
    uint64_t *vals = (uint64_t *)glorp_malloc(N_KEYS * sizeof(uint64_t));
    bool *alive = (bool *)glorp_malloc(N_KEYS * sizeof(bool));

    uint64_t rng = 0x576F726D686F6C65ULL;
    for (uint32_t i = 0; i < N_KEYS; i++) {
        klens[i] = gen_hierarchical_key(i, &rng, keys[i]);
        vals[i] = glorp_splitmix64(&rng);
        alive[i] = true;
    }

    // Insert in shuffled order
    uint32_t *order = (uint32_t *)glorp_malloc(N_KEYS * sizeof(uint32_t));
    for (uint32_t i = 0; i < N_KEYS; i++) order[i] = i;
    for (uint32_t i = N_KEYS - 1u; i > 0; i--) {
        uint32_t j = (uint32_t)(glorp_splitmix64(&rng) % (i + 1u));
        uint32_t tmp = order[i];
        order[i] = order[j];
        order[j] = tmp;
    }
    for (uint32_t i = 0; i < N_KEYS; i++) {
        uint32_t k = order[i];
        idx.put(keys[k], klens[k], vals[k]);
    }

    if (!idx.verify_invariants() || idx.total_keys != N_KEYS) {
        return 0xDEAD0001ULL;
    }

    // Update 400 existing keys & delete 256 keys
    for (uint32_t i = 0; i < 400; i++) {
        uint32_t k = (i * 17u) % N_KEYS;
        vals[k] ^= 0xA5A5A5A55A5A5A5AULL;
        idx.put(keys[k], klens[k], vals[k]);
    }
    for (uint32_t i = 0; i < 256; i++) {
        uint32_t k = (i * 7u + 3u) % N_KEYS;
        if (alive[k]) {
            if (!idx.del(keys[k], klens[k])) return 0xDEAD0002ULL;
            alive[k] = false;
        }
    }

    if (!idx.verify_invariants()) {
        return 0xDEAD0003ULL;
    }

    uint64_t checksum = glorp_fnv1a64_init();
    checksum = glorp_fnv1a64_u64(checksum, idx.total_keys);
    checksum = glorp_fnv1a64_u64(checksum, idx.leaf_count);
    checksum = glorp_fnv1a64_u64(checksum, idx.prefix_map.count);

    // Point lookups (all N_KEYS: verify alive get exact value, deleted return false)
    for (uint32_t i = 0; i < N_KEYS; i++) {
        uint64_t got = 0;
        bool found = idx.get(keys[i], klens[i], &got);
        if (found != alive[i]) return 0xDEAD0004ULL ^ i;
        if (found && got != vals[i]) return 0xDEAD0005ULL ^ i;
        checksum = glorp_fnv1a64_u64(checksum, found ? got : 0xFEEDFACEULL);
    }

    // Multi-leaf ordered range scans
    for (uint32_t q = 0; q < 64; q++) {
        uint32_t start_id = (uint32_t)(glorp_splitmix64(&rng) % N_KEYS);
        uint64_t rhash = 0;
        uint32_t cnt = idx.range_scan(keys[start_id], klens[start_id], 48u, &rhash);
        checksum = glorp_fnv1a64_u64(checksum, rhash ^ cnt);
    }

    return checksum;
}
