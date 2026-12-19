#include "jfa.hpp"
#include "glorp_shim.h"

void *operator new(size_t s) { return glorp_malloc(s); }
void *operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void *p) noexcept { glorp_free(p); }
void operator delete(void *p, size_t) noexcept { glorp_free(p); }
void operator delete[](void *p) noexcept { glorp_free(p); }
void operator delete[](void *p, size_t) noexcept { glorp_free(p); }

namespace {

bool verify_jfa_kat() {
    // 16x16 grid with 2 seeds: (2, 2) id=1 and (13, 13) id=2
    jfa::SeedGrid ping = jfa::alloc_seed_grid(16, 16);
    jfa::SeedGrid pong = jfa::alloc_seed_grid(16, 16);
    ping.sx[2 * 16 + 2] = 2.0f;
    ping.sy[2 * 16 + 2] = 2.0f;
    ping.id[2 * 16 + 2] = 1;
    ping.sx[13 * 16 + 13] = 13.0f;
    ping.sy[13 * 16 + 13] = 13.0f;
    ping.id[13 * 16 + 13] = 2;

    jfa::run_jfa_relaxed(ping, pong, 1);

    // Origin (0,0) must belong to seed 1; (15,15) must belong to seed 2; (7,7) closer to (2,2) (d2=50 vs 72)
    return ping.id[0] == 1 && ping.id[15 * 16 + 15] == 2 && ping.id[7 * 16 + 7] == 1;
}

}  // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    if (!verify_jfa_kat()) return 0ULL;

    jfa::SdfScene scene;
    jfa::build_vector_glyph_scene(scene);
    jfa::SeedGrid pong = jfa::alloc_seed_grid(jfa::GRID_W, jfa::GRID_H);

    // 1. Exact-quality boundary JFA -> Euclidean SDF
    jfa::run_jfa_relaxed(scene.boundary_all, pong, 1);
    float *sdf_all = static_cast<float *>(glorp_malloc(jfa::GRID_N * sizeof(float)));
    jfa::compute_signed_distance(scene.boundary_all, scene.inside_mask, sdf_all);

    // 2. Three-channel (R, G, B) MSDF JFA passes
    float *sdf_ch[3];
    for (int c = 0; c < 3; ++c) {
        jfa::run_jfa_relaxed(scene.chan_seeds[c], pong, 1);
        sdf_ch[c] = static_cast<float *>(glorp_malloc(jfa::GRID_N * sizeof(float)));
        jfa::compute_signed_distance(scene.chan_seeds[c], scene.inside_mask, sdf_ch[c]);
    }

    // 3. 96-site Voronoi diagram via 1+JFA+1
    jfa::SeedGrid voronoi = jfa::alloc_seed_grid(jfa::GRID_W, jfa::GRID_H);
    jfa::seed_voronoi_sites(voronoi, 0x4A46413244ULL, 96);
    jfa::run_jfa_relaxed(voronoi, pong, 1);

    return jfa::render_and_encode_sdf(
        scene,
        sdf_all,
        sdf_ch[0],
        sdf_ch[1],
        sdf_ch[2],
        voronoi
    );
}
