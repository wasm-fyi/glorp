#include "crdt.hpp"

static constexpr uint32_t NUM_REPLICAS = 5u;
static constexpr uint32_t DELTA_RING   = 64u;

static CRDTMap g_reps[NUM_REPLICAS];
static CRDTMap g_deltas[DELTA_RING];
static CRDTMap g_kat_a, g_kat_b, g_kat_c, g_kat_tmp1, g_kat_tmp2, g_kat_d, g_kat_d2, g_kat_lhs;

static uint64_t verify_crdt_kat(void) {
    g_kat_a.init(0);
    g_kat_b.init(1);
    g_kat_c.init(2);

    /* 1. Add-Wins OR-Set test: R0 adds elem 10; R1 observes and removes 10;
       concurrently R0 re-adds 10 -> after join, 10 MUST be present! */
    g_kat_a.orset_add(1u, 10u, g_kat_d);
    g_kat_b.join(g_kat_d);
    if (!g_kat_b.orset_contains(1u, 10u)) return 0xDEAD6001ULL;

    g_kat_b.orset_remove(1u, 10u, g_kat_d);
    g_kat_a.orset_add(1u, 10u, g_kat_d2);

    g_kat_a.join(g_kat_d);
    g_kat_b.join(g_kat_d2);
    if (!g_kat_a.orset_contains(1u, 10u) || !g_kat_b.orset_contains(1u, 10u)) {
        return 0xDEAD6002ULL;
    }

    /* 2. Enable-Wins Flag test: R0 enables flag 2; R1 observes then disables while R0 re-enables */
    g_kat_a.ew_enable(2u, g_kat_d);
    g_kat_b.join(g_kat_d);
    g_kat_b.ew_disable(2u, g_kat_d);
    g_kat_a.ew_enable(2u, g_kat_d2);
    g_kat_a.join(g_kat_d);
    g_kat_b.join(g_kat_d2);
    if (!g_kat_a.ew_read(2u) || !g_kat_b.ew_read(2u)) {
        return 0xDEAD6003ULL;
    }

    /* 3. LWW-Register tie-break & causal merge */
    g_kat_a.lww_put(3u, 111ULL, 50ULL, g_kat_d);
    g_kat_b.lww_put(3u, 222ULL, 50ULL, g_kat_d);
    g_kat_c.lww_put(3u, 333ULL, 40ULL, g_kat_d);

    /* Algebraic laws: Commutativity, Associativity, Idempotence */
    g_kat_tmp1 = g_kat_a;
    g_kat_tmp1.join(g_kat_b);
    g_kat_tmp2 = g_kat_b;
    g_kat_tmp2.join(g_kat_a);
    if (g_kat_tmp1.canonical_digest() != g_kat_tmp2.canonical_digest()) {
        return 0xDEAD6004ULL;
    }

    /* Associativity: (A ⊔ B) ⊔ C == A ⊔ (B ⊔ C) */
    g_kat_tmp1.join(g_kat_c);
    g_kat_tmp2 = g_kat_b;
    g_kat_tmp2.join(g_kat_c);
    g_kat_lhs = g_kat_a;
    g_kat_lhs.join(g_kat_tmp2);
    if (g_kat_tmp1.canonical_digest() != g_kat_lhs.canonical_digest()) {
        return 0xDEAD6005ULL;
    }

    /* Higher replica id wins LWW tie at ts=50 */
    uint64_t val = 0;
    if (!g_kat_lhs.lww_get(3u, val) || val != 222ULL) {
        return 0xDEAD6006ULL;
    }

    /* Idempotence: join(S, S) == S */
    uint64_t before = g_kat_lhs.canonical_digest();
    g_kat_lhs.join(g_kat_lhs);
    if (g_kat_lhs.canonical_digest() != before) {
        return 0xDEAD6007ULL;
    }
    return 0;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t kat = verify_crdt_kat();
    if (kat != 0) return kat;

    for (uint32_t r = 0; r < NUM_REPLICAS; r++) {
        g_reps[r].init((uint8_t)r);
    }

    uint64_t rng = 0x9e3779b97f4a7c15ULL;
    uint64_t h = glorp_fnv1a64_init();
    uint64_t lamport = 100;

    for (uint32_t epoch = 0; epoch < 6; epoch++) {
        uint32_t d_count = 0;

        /* Partitioned concurrent writes across all 5 replicas */
        for (uint32_t step = 0; step < 48; step++) {
            uint8_t rid = (uint8_t)((step + epoch) % NUM_REPLICAS);
            uint64_t rnd = glorp_splitmix64(&rng);
            uint32_t op = (uint32_t)(rnd % 6u);
            uint32_t key = (uint32_t)((rnd >> 8) & 15u);
            lamport += 1u + (rnd & 3u);

            CRDTMap &delta = g_deltas[d_count++ % DELTA_RING];
            if (op == 0) {
                g_reps[rid].lww_put(key, rnd, lamport, delta);
            } else if (op == 1) {
                g_reps[rid].lww_remove(key, delta);
            } else if (op == 2 || op == 3) {
                uint32_t elem = (uint32_t)((rnd >> 16) & 31u);
                g_reps[rid].orset_add(100u + (key & 7u), elem, delta);
            } else if (op == 4) {
                uint32_t elem = (uint32_t)((rnd >> 16) & 31u);
                g_reps[rid].orset_remove(100u + (key & 7u), elem, delta);
            } else {
                if ((step & 1u) == 0u) g_reps[rid].ew_enable(200u + (key & 7u), delta);
                else g_reps[rid].ew_disable(200u + (key & 7u), delta);
            }

            /* Partial out-of-order gossip within partition subgroups */
            if ((step & 3u) == 3u) {
                uint8_t peer = (uint8_t)((rid + 2u) % NUM_REPLICAS);
                uint32_t idx = (d_count - 2u) % DELTA_RING;
                g_reps[peer].join(g_deltas[idx]);
                g_reps[peer].join(delta);
            }
        }

        /* Full anti-entropy synchronization round (different delivery orders per replica) */
        for (uint32_t r = 0; r < NUM_REPLICAS; r++) {
            for (uint32_t p = 0; p < NUM_REPLICAS; p++) {
                uint32_t src = (r + p) % NUM_REPLICAS;
                if (src != r) {
                    g_reps[r].join(g_reps[src]);
                }
            }
        }
        /* Second pass ensures complete transitive convergence */
        for (uint32_t r = NUM_REPLICAS; r > 0; r--) {
            g_reps[r - 1].join(g_reps[0]);
        }

        uint64_t d0 = g_reps[0].canonical_digest();
        for (uint32_t r = 1; r < NUM_REPLICAS; r++) {
            if (g_reps[r].canonical_digest() != d0 || !g_reps[r].ctx.equals(g_reps[0].ctx)) {
                return 0xDEAD6008ULL | ((uint64_t)epoch << 8) | r;
            }
        }
        h = glorp_fnv1a64_u64(h, d0);
    }

    /* Query converged state across LWW, ORSet, EWFlag */
    for (uint32_t k = 0; k < 16; k++) {
        uint64_t v = 0;
        if (g_reps[0].lww_get(k, v)) {
            h = glorp_fnv1a64_u64(h, v);
        }
    }
    for (uint32_t k = 0; k < 8; k++) {
        h = glorp_fnv1a64_u64(h, g_reps[0].orset_size(100u + k));
        if (g_reps[0].ew_read(200u + k)) {
            h = glorp_fnv1a64_u64(h, 0x1000ULL + k);
        }
    }
    h = glorp_fnv1a64_u64(h, g_reps[0].entry_count);
    return h;
}
