#include "hld_rmq.h"
#include "glorp_shim.h"

static PathAgg ref_path_climb(const HldTree *t, int32_t u, int32_t v, int32_t *out_lca) {
    PathAgg res = { .sum = 0, .max_val = -2147483647 - 1, .xor_val = 0 };
    int32_t a = u, b = v;
    while (t->depth[a] > t->depth[b]) {
        int32_t val = t->node_val[a];
        res.sum += val;
        if (val > res.max_val) res.max_val = val;
        res.xor_val ^= (uint32_t)val;
        a = t->parent[a];
    }
    while (t->depth[b] > t->depth[a]) {
        int32_t val = t->node_val[b];
        res.sum += val;
        if (val > res.max_val) res.max_val = val;
        res.xor_val ^= (uint32_t)val;
        b = t->parent[b];
    }
    while (a != b) {
        int32_t va = t->node_val[a];
        int32_t vb = t->node_val[b];
        res.sum += va + vb;
        if (va > res.max_val) res.max_val = va;
        if (vb > res.max_val) res.max_val = vb;
        res.xor_val ^= (uint32_t)va ^ (uint32_t)vb;
        a = t->parent[a];
        b = t->parent[b];
    }
    int32_t vl = t->node_val[a];
    res.sum += vl;
    if (vl > res.max_val) res.max_val = vl;
    res.xor_val ^= (uint32_t)vl;
    *out_lca = a;
    return res;
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    uint64_t hash = glorp_fnv1a64_init();
    uint64_t rng = 0x20261218ABCD9876ULL;

    // Phase 1: Exact verification on 256-node tree (static RMQ + dynamic HLD + O(1) LCA)
    const uint32_t N1 = 256;
    HldTree *t1 = hld_create(N1);
    for (uint32_t i = 0; i < N1; i++) {
        hld_set_init_val(t1, (int32_t)i, (int32_t)((glorp_splitmix64(&rng) & 0x7FFF) + 1));
    }
    for (uint32_t i = 1; i < N1; i++) {
        // Mix deep chains (i-1) and random parent attachments
        int32_t p = (i < 64 && (i & 3) != 0) ? (int32_t)(i - 1) : (int32_t)(glorp_splitmix64(&rng) % i);
        hld_add_edge(t1, p, (int32_t)i);
    }
    hld_build(t1, 0);

    // Verify static O(1) per-chain Sparse Table RMQ vs climbing oracle before updates
    for (uint32_t q = 0; q < 400; q++) {
        int32_t u = (int32_t)(glorp_splitmix64(&rng) % N1);
        int32_t v = (int32_t)(glorp_splitmix64(&rng) % N1);
        int32_t ref_lca = -1;
        PathAgg ref = ref_path_climb(t1, u, v, &ref_lca);
        if (hld_lca_rmq(t1, u, v) != ref_lca || hld_lca_walk(t1, u, v) != ref_lca) {
            return 0xDEAD0001ULL;
        }
        if (hld_query_path_static_rmq(t1, u, v) != ref.max_val) {
            return 0xDEAD0002ULL;
        }
        PathAgg dyn = hld_query_path(t1, u, v);
        if (dyn.sum != ref.sum || dyn.max_val != ref.max_val || dyn.xor_val != ref.xor_val) {
            return 0xDEAD0003ULL;
        }
        hash = glorp_fnv1a64_u64(hash, ((uint64_t)(uint32_t)dyn.sum << 32) | (uint64_t)dyn.xor_val);
    }

    // Interleaved point updates and queries verified against climbing oracle
    for (uint32_t step = 0; step < 500; step++) {
        int32_t u = (int32_t)(glorp_splitmix64(&rng) % N1);
        int32_t nv = (int32_t)((glorp_splitmix64(&rng) & 0xFFFF) + 1);
        hld_update_node(t1, u, nv);

        int32_t a = (int32_t)(glorp_splitmix64(&rng) % N1);
        int32_t b = (int32_t)(glorp_splitmix64(&rng) % N1);
        int32_t ref_lca = -1;
        PathAgg ref = ref_path_climb(t1, a, b, &ref_lca);
        PathAgg dyn = hld_query_path(t1, a, b);
        if (dyn.sum != ref.sum || dyn.max_val != ref.max_val || dyn.xor_val != ref.xor_val) {
            return 0xDEAD0004ULL;
        }
        // Check subtree max via segment tree vs SIMD flat-array scan
        int32_t root_sub = (int32_t)(glorp_splitmix64(&rng) % N1);
        PathAgg sub = hld_query_subtree(t1, root_sub);
        int32_t simd_m = hld_simd_flat_max(t1, (uint32_t)t1->tin[root_sub], (uint32_t)t1->tout[root_sub]);
        if (sub.max_val != simd_m) {
            return 0xDEAD0005ULL;
        }
        hash = glorp_fnv1a64_u64(hash, (uint64_t)(uint32_t)sub.sum ^ (uint64_t)(uint32_t)simd_m);
    }

    // Phase 2: Large 8192-node tree with O(1) RMQ LCA + HLD path queries & updates
    const uint32_t N2 = 8192;
    HldTree *t2 = hld_create(N2);
    for (uint32_t i = 0; i < N2; i++) {
        hld_set_init_val(t2, (int32_t)i, (int32_t)((glorp_splitmix64(&rng) & 0xFFFFF) + 1));
    }
    for (uint32_t i = 1; i < N2; i++) {
        int32_t p;
        if (i < 512 && (i % 5) != 0) {
            p = (int32_t)(i - 1);
        } else {
            p = (int32_t)(glorp_splitmix64(&rng) % i);
        }
        hld_add_edge(t2, p, (int32_t)i);
    }
    hld_build(t2, 0);

    for (uint32_t op = 0; op < 8000; op++) {
        uint64_t r = glorp_splitmix64(&rng);
        if ((r & 3) == 0) {
            int32_t u = (int32_t)(glorp_splitmix64(&rng) % N2);
            int32_t nv = (int32_t)((glorp_splitmix64(&rng) & 0xFFFFF) + 1);
            hld_update_node(t2, u, nv);
        } else {
            int32_t u = (int32_t)(glorp_splitmix64(&rng) % N2);
            int32_t v = (int32_t)(glorp_splitmix64(&rng) % N2);
            int32_t lca1 = hld_lca_rmq(t2, u, v);
            int32_t lca2 = hld_lca_walk(t2, u, v);
            if (lca1 != lca2) return 0xDEAD0006ULL;
            PathAgg pa = hld_query_path(t2, u, v);
            hash = glorp_fnv1a64_u64(hash, ((uint64_t)(uint32_t)lca1 << 32) | (uint64_t)(uint32_t)pa.max_val);
            hash = glorp_fnv1a64_u64(hash, ((uint64_t)(uint32_t)pa.sum << 32) | (uint64_t)pa.xor_val);
        }
    }

    return hash;
}
