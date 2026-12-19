#include "dsu.hpp"
#include "glorp_shim.h"
#include "xxhash.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }

static bool naive_bfs_connected(int32_t n, const EdgeInterval *ivs, int32_t n_ivs, int32_t t, int32_t src, int32_t dst) {
    if (src == dst) return true;
    uint8_t *vis = static_cast<uint8_t *>(glorp_calloc(static_cast<size_t>(n), 1));
    int32_t *q = static_cast<int32_t *>(glorp_malloc(sizeof(int32_t) * static_cast<size_t>(n)));
    int32_t qh = 0, qt = 0;
    vis[src] = 1;
    q[qt++] = src;
    bool ok = false;
    while (qh < qt) {
        int32_t u = q[qh++];
        for (int32_t i = 0; i < n_ivs; ++i) {
            if (ivs[i].l <= t && t <= ivs[i].r) {
                int32_t w = -1;
                if (ivs[i].u == u) w = ivs[i].v;
                else if (ivs[i].v == u) w = ivs[i].u;
                if (w >= 0 && !vis[w]) {
                    if (w == dst) {
                        ok = true;
                        break;
                    }
                    vis[w] = 1;
                    q[qt++] = w;
                }
            }
        }
        if (ok) break;
    }
    glorp_free(q);
    glorp_free(vis);
    return ok;
}

static uint64_t run_timeline(
    int32_t n,
    int32_t n_time,
    int32_t n_ivs,
    int32_t n_queries,
    uint64_t seed,
    int32_t slab_offset,
    bool audit_bfs
) {
    uint64_t rng = seed;
    EdgeInterval *ivs = static_cast<EdgeInterval *>(glorp_malloc(sizeof(EdgeInterval) * static_cast<size_t>(n_ivs)));
    TimeQuery *qs = static_cast<TimeQuery *>(glorp_malloc(sizeof(TimeQuery) * static_cast<size_t>(n_queries)));
    QueryAnswer *ans = static_cast<QueryAnswer *>(glorp_malloc(sizeof(QueryAnswer) * static_cast<size_t>(n_queries)));

    TimeSegTree seg;
    seg.init(n, n_time, n_ivs);

    int32_t guard_sum = 0;
    for (int32_t i = 0; i < n_ivs; ++i) {
        int32_t u = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(n));
        int32_t v = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(n));
        if (u == v) v = (u + 1) % n;
        int32_t t1 = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(n_time));
        int32_t span = static_cast<int32_t>((glorp_splitmix64(&rng) % static_cast<uint64_t>(n_time / 3 + 1)) + 1);
        int32_t t2 = t1 + span;
        if (t2 >= n_time) t2 = n_time - 1;
        guard_sum += guard_timeline_event(u, v, n, t1, t2);
        ivs[i] = {u, v, t1, t2};
        seg.add_interval(t1, t2, u, v);
    }

    // Exercise Wasm 3.0 try_table exception guard on synthetic out-of-bounds checks
    guard_sum += guard_timeline_event(-1, 0, n, 0, 1);
    guard_sum += guard_timeline_event(0, 1, n, 5, 2);

    for (int32_t i = 0; i < n_queries; ++i) {
        int32_t t = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(n_time));
        int32_t u = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(n));
        int32_t v = static_cast<int32_t>(glorp_splitmix64(&rng) % static_cast<uint64_t>(n));
        qs[i] = {t, u, v, i};
    }

    seg.solve(qs, n_queries, ans);

    int32_t audit_matches = 0;
    if (audit_bfs) {
        int32_t step = n_queries > 32 ? n_queries / 32 : 1;
        for (int32_t i = 0; i < n_queries; i += step) {
            bool exact = naive_bfs_connected(n, ivs, n_ivs, qs[i].t, qs[i].u, qs[i].v);
            if (exact == (ans[i].connected != 0)) {
                audit_matches += 1;
            } else {
                audit_matches -= 1000;
            }
        }
    }

    int32_t bytes = n_queries * static_cast<int32_t>(sizeof(QueryAnswer));
    slab_store_results(slab_offset, static_cast<int32_t>(reinterpret_cast<uintptr_t>(ans)), bytes);

    uint64_t xxh = XXH64(ans, static_cast<size_t>(bytes), seed);
    uint64_t sh = simd_hash_answers(ans, n_queries);
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, xxh);
    h = glorp_fnv1a64_u64(h, sh);
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(guard_sum));
    h = glorp_fnv1a64_u64(h, static_cast<uint64_t>(audit_matches));
    return h;
}

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    slab_reset();

    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, run_timeline(48, 256, 420, 256, 0x1111222233334444ULL, 0, true));
    h = glorp_fnv1a64_u64(h, run_timeline(180, 1024, 2400, 1024, 0x5555666677778888ULL, 16384, false));
    h = glorp_fnv1a64_u64(h, run_timeline(320, 2048, 4800, 2048, 0x9999aaaabbbbccccULL, 65536, false));
    h = glorp_fnv1a64_u64(h, slab_digest(131072));
    return h;
}
