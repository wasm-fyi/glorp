#include "fmm.h"
#include "xxhash.h"

static inline int32_t qround(double x) {
    if (x > 2.0e9) return 2000000000;
    if (x < -2.0e9) return -2000000000;
    return (int32_t)(x >= 0.0 ? (x + 0.5) : (x - 0.5));
}

static uint64_t hash_fmm_result(uint64_t seed, const TriMesh *m, const FmmResult *r) {
    int32_t *qdist = (int32_t *)glorp_malloc((size_t)m->num_verts * sizeof(int32_t));
    for (int32_t i = 0; i < m->num_verts; i++) {
        qdist[i] = qround((double)r->dist[i] * 100000.0);
    }
    uint64_t h = XXH64(qdist, (size_t)m->num_verts * sizeof(int32_t), seed);
    h = XXH64(r->source_id, (size_t)m->num_verts * sizeof(int32_t), h);

    float metrics[2] = { 0.0f, 0.0f };
    fmm_mem_wavefront_metrics(m->num_verts, metrics);
    int32_t meta_words[8] = {
        m->obtuse_corners,
        (int32_t)r->unfolded_updates,
        (int32_t)r->direct_updates,
        (int32_t)r->causal_violations,
        (int32_t)r->lipschitz_violations,
        qround((double)r->max_dist * 100000.0),
        qround((double)metrics[0] * 100.0),
        qround((double)metrics[1] * 100.0),
    };
    h = XXH64(meta_words, sizeof(meta_words), h);
    glorp_free(qdist);
    return h;
}

__attribute__((export_name("benchmark")))
uint64_t benchmark(void) {
    glorp_heap_reset();
    fmm_mem_reset();

    uint64_t acc = 0xFA57EA1C00000001ULL;

    /* 1. Anisotropic sheared terrain mesh (28 x 28 = 841 verts, 1568 tris) with abundant obtuse triangles */
    TriMesh *terrain = build_anisotropic_terrain_mesh(28, 28);
    if (terrain->obtuse_corners < 200) return 0xDEAD0001ULL;

    int32_t t_sources[3] = { 0, 14 * 29 + 14, 28 * 29 + 22 };
    FmmResult r_terrain = run_fast_marching(terrain, t_sources, 3);
    if (r_terrain.unfolded_updates < 50) {
        return 0xDEAD0010ULL | r_terrain.unfolded_updates;
    }
    if (r_terrain.lipschitz_violations > 0) {
        return 0xDEAD0020ULL | r_terrain.lipschitz_violations;
    }
    acc = hash_fmm_result(acc, terrain, &r_terrain);

    /* 2. Sheared closed genus-1 torus mesh (26 x 18 = 468 verts, 936 tris) */
    fmm_mem_reset();
    TriMesh *torus = build_sheared_torus_mesh(26, 18);
    if (torus->obtuse_corners < 100) return 0xDEAD0003ULL;

    int32_t o_sources[2] = { 0, 13 * 18 + 9 };
    FmmResult r_torus = run_fast_marching(torus, o_sources, 2);
    if (r_torus.unfolded_updates < 30) {
        return 0xDEAD0030ULL | r_torus.unfolded_updates;
    }
    if (r_torus.lipschitz_violations > 0) {
        return 0xDEAD0040ULL | r_torus.lipschitz_violations;
    }
    acc = hash_fmm_result(acc, torus, &r_torus);

    /* Relaxed-SIMD cross-check mix over wavefront metrics */
    v128_t va = wasm_f32x4_make(r_terrain.max_dist, r_terrain.mean_dist, r_torus.max_dist, r_torus.mean_dist);
    v128_t vb = wasm_f32x4_make(13.5f, 17.25f, 19.75f, 23.125f);
    v128_t vc = wasm_f32x4_relaxed_madd(va, vb, wasm_f32x4_splat(1.0f));
    int32_t qv[4];
    for (int i = 0; i < 4; i++) {
        qv[i] = qround((double)((float *)&vc)[i] * 10000.0);
    }
    acc = XXH64(qv, sizeof(qv), acc);

    return acc;
}
