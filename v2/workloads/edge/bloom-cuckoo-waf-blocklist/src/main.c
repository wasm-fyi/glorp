#include "cuckoo_filter.h"
#include "glorp_shim.h"
#include <string.h>

typedef struct {
    uint8_t ip_version; /* 4 or 6 */
    uint8_t action_tag;
    uint16_t asn;
    uint8_t ip[16];
    uint8_t ja3_md5[16];
} WafSignature;

static void synthesize_sig(WafSignature *sig, uint32_t idx, uint32_t epoch) {
    uint64_t seed = ((uint64_t)idx << 32) ^ ((uint64_t)epoch * 0x9E3779B97F4A7C15ULL) ^ 0xA5A55A5A12345678ULL;
    uint64_t r0 = glorp_splitmix64(&seed);
    uint64_t r1 = glorp_splitmix64(&seed);
    uint64_t r2 = glorp_splitmix64(&seed);
    uint64_t r3 = glorp_splitmix64(&seed);

    memset(sig, 0, sizeof(*sig));
    sig->ip_version = (r0 & 1u) ? 6u : 4u;
    sig->action_tag = (uint8_t)((r0 >> 8) & 0x0Fu);
    sig->asn = (uint16_t)(1000u + ((r0 >> 16) % 60000u));

    if (sig->ip_version == 4u) {
        uint32_t ipv4 = (uint32_t)(r1 ^ (r1 >> 32));
        memcpy(sig->ip, &ipv4, 4u);
    } else {
        memcpy(sig->ip, &r1, 8u);
        memcpy(sig->ip + 8, &r2, 8u);
    }
    memcpy(sig->ja3_md5, &r2, 8u);
    memcpy(sig->ja3_md5 + 8, &r3, 8u);
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    /* 4096 buckets * 4 slots = 16,384 slots (~75-80% peak load factor) */
    CuckooFilter *cf = cuckoo_create(4096u);
    if (!cf) return 0ULL;

    WafSignature sig;
    uint64_t h = glorp_fnv1a64_init();

    const uint32_t initial_rules = 10000u;
    uint32_t insert_ok = 0;
    for (uint32_t i = 0; i < initial_rules; i++) {
        synthesize_sig(&sig, i, 1u);
        if (cuckoo_insert(cf, &sig, sizeof(sig))) {
            insert_ok++;
        }
    }

    /* Verify zero false negatives on active rules */
    uint32_t fn_check_hits = 0;
    for (uint32_t i = 0; i < initial_rules; i++) {
        synthesize_sig(&sig, i, 1u);
        if (cuckoo_lookup(cf, &sig, sizeof(sig))) {
            fn_check_hits++;
        }
    }

    /* Rolling threat-feed expiration: remove 2,500 stale botnet signatures */
    uint32_t delete_ok = 0;
    for (uint32_t i = 0; i < 2500u; i++) {
        synthesize_sig(&sig, i * 4u, 1u);
        if (cuckoo_delete(cf, &sig, sizeof(sig))) {
            delete_ok++;
        }
    }

    /* Insert 3,200 emerging zero-day JA3 signatures */
    uint32_t new_insert_ok = 0;
    for (uint32_t i = 0; i < 3200u; i++) {
        synthesize_sig(&sig, i, 2u);
        if (cuckoo_insert(cf, &sig, sizeof(sig))) {
            new_insert_ok++;
        }
    }

    /* Probe 36,000 live edge requests (mix of epoch-1 active, epoch-1 expired, epoch-2, and benign) */
    uint32_t blocked = 0;
    uint32_t allowed = 0;
    uint64_t state = 0xD1B54A32D192ED03ULL;
    for (uint32_t q = 0; q < 36000u; q++) {
        uint64_t r = glorp_splitmix64(&state);
        uint32_t kind = (uint32_t)(r & 3u);
        if (kind == 0u) {
            uint32_t idx = (uint32_t)((r >> 8) % initial_rules);
            synthesize_sig(&sig, idx, 1u);
        } else if (kind == 1u) {
            uint32_t idx = (uint32_t)((r >> 8) % 3200u);
            synthesize_sig(&sig, idx, 2u);
        } else {
            /* Benign client traffic */
            synthesize_sig(&sig, q + 100000u, 99u);
        }
        bool hit = cuckoo_lookup(cf, &sig, sizeof(sig));
        if (hit) blocked++;
        else allowed++;
    }

    uint32_t occupied_simd = cuckoo_count_occupied_simd(cf);

    h = glorp_fnv1a64_u64(h, insert_ok);
    h = glorp_fnv1a64_u64(h, fn_check_hits);
    h = glorp_fnv1a64_u64(h, delete_ok);
    h = glorp_fnv1a64_u64(h, new_insert_ok);
    h = glorp_fnv1a64_u64(h, blocked);
    h = glorp_fnv1a64_u64(h, allowed);
    h = glorp_fnv1a64_u64(h, cf->total_kicks);
    h = glorp_fnv1a64_u64(h, occupied_simd);
    h = glorp_fnv1a64_u64(h, cf->item_count);
    h = glorp_fnv1a64_u64(h, cf->stash_len);
    return h;
}
