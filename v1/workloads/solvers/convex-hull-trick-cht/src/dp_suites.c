#include "cht.h"
#include "xxhash.h"

static uint64_t hash_i64_array(const int64_t* arr, uint32_t n) {
    return XXH64(arr, (size_t)n * sizeof(int64_t), 0x9e3779b97f4a7c15ULL);
}

/* Suite 1: Batch Scheduling / Partition DP with monotonic slopes
 * dp[i] = min_{0 <= j < i} ( dp[j] + (S[i] - S[j])^2 + C )
 *       = S[i]^2 + C + min_{j < i} ( -2*S[j]*S[i] + (dp[j] + S[j]^2) )
 * Cross-verified across Monotonic Deque CHT, Li Chao Tree, and O(n^2) oracle.
 */
static uint64_t suite_batch_scheduling(void) {
    const uint32_t N = 3000;
    int64_t* pref = (int64_t*)glorp_malloc((N + 1) * sizeof(int64_t));
    int64_t* dp_dq = (int64_t*)glorp_malloc((N + 1) * sizeof(int64_t));
    int64_t* dp_lc = (int64_t*)glorp_malloc((N + 1) * sizeof(int64_t));

    uint64_t rng = 0x123456789abcdef0ULL;
    pref[0] = 0;
    for (uint32_t i = 1; i <= N; i++) {
        uint64_t r = glorp_splitmix64(&rng);
        int64_t w = (int64_t)(r % 45ULL) + 5LL;
        pref[i] = pref[i - 1] + w;
    }
    const int64_t C = 2500LL;

    ChtDeque dq;
    cht_deque_init(&dq, N + 4, false);
    LiChaoTree lc;
    lichao_init(&lc, N * 20, 0, pref[N] + 10, false);
    int32_t root = -1;

    dp_dq[0] = 0;
    dp_lc[0] = 0;
    cht_deque_push_mono(&dq, (Line){0, 0});
    root = lichao_insert_mut(&lc, root, (Line){0, 0});

    for (uint32_t i = 1; i <= N; i++) {
        int64_t s = pref[i];
        int64_t best_dq = cht_deque_query_mono(&dq, s);
        int64_t best_lc = lichao_query(&lc, root, s);
        if (best_dq != best_lc) __builtin_trap();

        dp_dq[i] = s * s + C + best_dq;
        dp_lc[i] = s * s + C + best_lc;

        Line ln = {-2LL * s, dp_dq[i] + s * s};
        cht_deque_push_mono(&dq, ln);
        root = lichao_insert_mut(&lc, root, ln);
    }

    // Brute-force O(n^2) oracle on first 160 elements
    for (uint32_t i = 1; i <= 160; i++) {
        int64_t ref = CHT_INF;
        for (uint32_t j = 0; j < i; j++) {
            int64_t d = pref[i] - pref[j];
            int64_t cand = dp_dq[j] + d * d + C;
            if (cand < ref) ref = cand;
        }
        if (ref != dp_dq[i]) __builtin_trap();
    }

    return hash_i64_array(dp_dq, N + 1);
}

/* Suite 2: Non-monotonic Slope 1D DP via Dynamic Li Chao Tree
 * dp[i] = min_{0 <= j < i} ( dp[j] + slope[j] * x[i] + offset[j] )
 * where slope[j] fluctuates arbitrarily in [-4000, +4000].
 */
static uint64_t suite_nonmono_lichao_dp(void) {
    const uint32_t N = 2500;
    int64_t* dp = (int64_t*)glorp_malloc((N + 1) * sizeof(int64_t));
    int64_t* x = (int64_t*)glorp_malloc((N + 1) * sizeof(int64_t));
    int64_t* slp = (int64_t*)glorp_malloc((N + 1) * sizeof(int64_t));
    int64_t* off = (int64_t*)glorp_malloc((N + 1) * sizeof(int64_t));

    uint64_t rng = 0xfeedfacecafebeefULL;
    for (uint32_t i = 0; i <= N; i++) {
        x[i] = (int64_t)((glorp_splitmix64(&rng) % 200001ULL)) - 100000LL;
        slp[i] = (int64_t)((glorp_splitmix64(&rng) % 8001ULL)) - 4000LL;
        off[i] = (int64_t)((glorp_splitmix64(&rng) % 2000001ULL));
    }

    LiChaoTree lc;
    lichao_init(&lc, N * 22, -100000LL, 100000LL, false);
    int32_t root = -1;

    dp[0] = 0;
    root = lichao_insert_mut(&lc, root, (Line){slp[0], off[0]});
    for (uint32_t i = 1; i <= N; i++) {
        dp[i] = lichao_query(&lc, root, x[i]);
        // Normalize transition offset to prevent unbounded growth
        int64_t b_i = (dp[i] >> 4) + off[i];
        root = lichao_insert_mut(&lc, root, (Line){slp[i], b_i});
    }

    // Verify first 160 entries against O(n^2) brute force
    for (uint32_t i = 1; i <= 160; i++) {
        int64_t ref = CHT_INF;
        for (uint32_t j = 0; j < i; j++) {
            int64_t b_j = (j == 0) ? off[0] : ((dp[j] >> 4) + off[j]);
            int64_t cand = slp[j] * x[i] + b_j;
            if (cand < ref) ref = cand;
        }
        if (ref != dp[i]) __builtin_trap();
    }

    return hash_i64_array(dp, N + 1);
}

/* Suite 3: Piecewise Segment-Restricted Li Chao Envelope (Max-envelope over [L, R]) */
static uint64_t suite_segment_lichao(void) {
    const uint32_t M = 1600;
    const uint32_t Q = 3000;
    int64_t* seg_l = (int64_t*)glorp_malloc(M * sizeof(int64_t));
    int64_t* seg_r = (int64_t*)glorp_malloc(M * sizeof(int64_t));
    Line* seg_ln = (Line*)glorp_malloc(M * sizeof(Line));
    int64_t* ans = (int64_t*)glorp_malloc(Q * sizeof(int64_t));

    LiChaoTree lc;
    lichao_init(&lc, 160000, -50000LL, 50000LL, true);
    int32_t root = -1;

    uint64_t rng = 0xabcdef0123456789ULL;
    for (uint32_t i = 0; i < M; i++) {
        int64_t a = (int64_t)(glorp_splitmix64(&rng) % 100001ULL) - 50000LL;
        int64_t b = (int64_t)(glorp_splitmix64(&rng) % 100001ULL) - 50000LL;
        if (a > b) { int64_t t = a; a = b; b = t; }
        seg_l[i] = a;
        seg_r[i] = b;
        seg_ln[i].m = (int64_t)(glorp_splitmix64(&rng) % 2001ULL) - 1000LL;
        seg_ln[i].b = (int64_t)(glorp_splitmix64(&rng) % 10000001ULL) - 5000000LL;
        root = lichao_insert_segment_mut(&lc, root, a, b, seg_ln[i]);
    }

    for (uint32_t q = 0; q < Q; q++) {
        int64_t xq = -50000LL + (int64_t)((q * 33ULL) % 100001ULL);
        int64_t got = lichao_query(&lc, root, xq);
        ans[q] = got;

        // Cross-verify first 120 queries against brute-force segment scan
        if (q < 120) {
            int64_t ref = -CHT_INF;
            for (uint32_t i = 0; i < M; i++) {
                if (seg_l[i] <= xq && xq <= seg_r[i]) {
                    int64_t v = eval_line(seg_ln[i], xq);
                    if (v > ref) ref = v;
                }
            }
            if (ref != got) __builtin_trap();
        }
    }

    return hash_i64_array(ans, Q);
}

/* Suite 4: Persistent Li Chao Tree DP on a Rooted Tree (1500 nodes)
 * Each node v inherits persistent root from parent[v], queries best ancestor relay line,
 * and inserts its own line into a new persistent root for its children.
 */
static uint64_t suite_persistent_tree_dp(void) {
    const uint32_t N = 1500;
    uint32_t* parent = (uint32_t*)glorp_malloc(N * sizeof(uint32_t));
    int64_t* depth = (int64_t*)glorp_malloc(N * sizeof(int64_t));
    int64_t* pcost = (int64_t*)glorp_malloc(N * sizeof(int64_t));
    int64_t* dp = (int64_t*)glorp_malloc(N * sizeof(int64_t));
    int32_t* roots = (int32_t*)glorp_malloc(N * sizeof(int32_t));

    uint64_t rng = 0x777788889999aaaaULL;
    parent[0] = 0;
    depth[0] = 0;
    pcost[0] = 0;
    for (uint32_t v = 1; v < N; v++) {
        // Connect to an ancestor-skewed deterministic tree
        uint32_t p = (uint32_t)(glorp_splitmix64(&rng) % v);
        if (v > 8 && (v % 3 != 0)) {
            uint32_t span = v < 12 ? v : 12;
            p = v - 1 - (uint32_t)(glorp_splitmix64(&rng) % span);
        }
        parent[v] = p;
        int64_t edge_w = (int64_t)(glorp_splitmix64(&rng) % 50ULL) + 1LL;
        depth[v] = depth[p] + edge_w;
        pcost[v] = (int64_t)(glorp_splitmix64(&rng) % 5000ULL) + 100LL;
    }

    LiChaoTree lc;
    lichao_init(&lc, N * 24, 0, depth[N - 1] + 50000LL, false);

    dp[0] = 0;
    roots[0] = lichao_insert_persistent(&lc, -1, (Line){0, 0});

    for (uint32_t v = 1; v < N; v++) {
        uint32_t p = parent[v];
        int64_t dv = depth[v];
        int64_t best = lichao_query(&lc, roots[p], dv);
        dp[v] = dv * dv + pcost[v] + best;

        // Verify against brute-force ancestor walk for first 200 nodes
        if (v < 200) {
            int64_t ref = CHT_INF;
            uint32_t u = p;
            while (true) {
                int64_t diff = dv - depth[u];
                int64_t cand = dp[u] + diff * diff + pcost[v];
                if (cand < ref) ref = cand;
                if (u == 0) break;
                u = parent[u];
            }
            if (ref != dp[v]) __builtin_trap();
        }

        roots[v] = lichao_insert_persistent(&lc, roots[p], (Line){-2LL * dv, dp[v] + dv * dv});
    }

    return hash_i64_array(dp, N);
}

uint64_t run_dp_suites(void) {
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, suite_batch_scheduling());
    h = glorp_fnv1a64_u64(h, suite_nonmono_lichao_dp());
    h = glorp_fnv1a64_u64(h, suite_segment_lichao());
    h = glorp_fnv1a64_u64(h, suite_persistent_tree_dp());
    return h;
}
