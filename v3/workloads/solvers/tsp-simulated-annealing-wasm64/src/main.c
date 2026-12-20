#include "glorp_shim.h"
#include "xxhash.h"
#include "sa_solver.h"

static uint64_t hash_sa_result(uint64_t h, const SAResult *res) {
    uint64_t meta[4] = {
        (uint64_t)res->n,
        (uint64_t)res->init_cost,
        (uint64_t)res->best_cost,
        (uint64_t)res->accepted_moves
    };
    h ^= XXH64(meta, sizeof(meta), h);
    h = glorp_fnv1a64_u64(h, XXH64(res->best_perm, (size_t)res->n * sizeof(int32_t), 0x9e3779b97f4a7c15ULL));
    return h;
}

static bool verify_perm(int32_t n, const int32_t *perm) {
    uint8_t *seen = (uint8_t *)glorp_calloc((size_t)n, 1);
    for (int32_t i = 0; i < n; ++i) {
        int32_t v = perm[i];
        if (v < 0 || v >= n || seen[v]) return false;
        seen[v] = 1;
    }
    return true;
}

uint64_t benchmark(void) {
    glorp_heap_reset();
    uint64_t h = glorp_fnv1a64_init();

    // 1. TSP KAT: 6x6 grid (36 cities, spacing 100 -> optimal = 3600) with Lam schedule
    {
        const int32_t n = 36;
        float *x = (float *)glorp_calloc(40, sizeof(float));
        float *y = (float *)glorp_calloc(40, sizeof(float));
        for (int32_t r = 0; r < 6; ++r) {
            for (int32_t c = 0; c < 6; ++c) {
                x[r * 6 + c] = (float)(c * 100);
                y[r * 6 + c] = (float)(r * 100);
            }
        }
        SAResult res = solve_tsp_sa(n, x, y, 25000, COOLING_LAM, 0x1122334455667788ULL);
        if (!verify_perm(n, res.best_perm) || res.best_cost >= res.init_cost || res.best_cost > 3900) {
            return 0xDEAD0001ULL;
        }
        h = hash_sa_result(h, &res);
    }

    // 2. TSP 80-city Euclidean instance: compare Lam adaptive vs geometric cooling
    {
        const int32_t n = 80;
        float *x = (float *)glorp_calloc(80, sizeof(float));
        float *y = (float *)glorp_calloc(80, sizeof(float));
        uint64_t rng = 0xAABBCCDDEEFF0011ULL;
        for (int32_t i = 0; i < n; ++i) {
            x[i] = (float)(glorp_splitmix64(&rng) % 5000u);
            y[i] = (float)(glorp_splitmix64(&rng) % 5000u);
        }
        SAResult r_lam = solve_tsp_sa(n, x, y, 30000, COOLING_LAM, 0xCAFEBABE12345678ULL);
        SAResult r_geo = solve_tsp_sa(n, x, y, 30000, COOLING_GEOMETRIC, 0xCAFEBABE12345678ULL);
        if (!verify_perm(n, r_lam.best_perm) || !verify_perm(n, r_geo.best_perm) ||
            r_lam.best_cost >= r_lam.init_cost || r_geo.best_cost >= r_geo.init_cost) {
            return 0xDEAD0002ULL;
        }
        h = hash_sa_result(h, &r_lam);
        h = hash_sa_result(h, &r_geo);
    }

    // 3. QAP 24-facility grid-flow layout optimization with Lam adaptive cooling
    {
        const int32_t n = 24;
        int32_t *flow = (int32_t *)glorp_calloc((size_t)n * n, sizeof(int32_t));
        int32_t *dist = (int32_t *)glorp_calloc((size_t)n * n, sizeof(int32_t));
        uint64_t rng = 0x7766554433221100ULL;
        for (int32_t i = 0; i < n; ++i) {
            int32_t ri = i / 6, ci = i % 6;
            for (int32_t j = 0; j < n; ++j) {
                int32_t rj = j / 6, cj = j % 6;
                int32_t md = (ri > rj ? ri - rj : rj - ri) + (ci > cj ? ci - cj : cj - ci);
                dist[i * n + j] = md;
                if (i < j) {
                    int32_t f = (int32_t)(glorp_splitmix64(&rng) % 12u);
                    flow[i * n + j] = f;
                    flow[j * n + i] = f;
                }
            }
        }
        SAResult r_qap = solve_qap_sa(n, flow, dist, 18000, COOLING_LAM, 0x9988776655443322ULL);
        if (!verify_perm(n, r_qap.best_perm) || r_qap.best_cost >= r_qap.init_cost) {
            return 0xDEAD0003ULL;
        }
        h = hash_sa_result(h, &r_qap);
    }

    return h;
}
