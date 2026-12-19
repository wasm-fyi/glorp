#include "rc3d.hpp"
#include "glorp_shim.h"
#include "meshoptimizer.h"
#include "xxhash.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();
    meshopt_setAllocator(glorp_malloc, glorp_free);

    rc3d::Scene scene;
    rc3d::build_scene(&scene);

    rc3d::CascadeSystem sys;
    rc3d::init_cascades(&sys);
    rc3d::trace_all_cascades(&scene, &sys);
    rc3d::merge_cascades_top_down(&sys);

    const int W = 64, H = 48;
    uint8_t* rgba = (uint8_t*)glorp_malloc((size_t)W * H * 4);
    uint64_t primary_hits = 0;
    rc3d::render_final_view(&scene, &sys, W, H, rgba, &primary_hits);

    XXH64_state_t* st = XXH64_createState();
    XXH64_reset(st, 0x3D4C5A5CADE3D001ULL);
    XXH64_update(st, rgba, (size_t)W * H * 4);
    XXH64_update(st, &scene.mesh_clusters, sizeof(scene.mesh_clusters));
    XXH64_update(st, &sys.rays_traced, sizeof(sys.rays_traced));
    XXH64_update(st, &sys.merges_done, sizeof(sys.merges_done));
    XXH64_update(st, &sys.mesh_hits, sizeof(sys.mesh_hits));
    XXH64_update(st, &primary_hits, sizeof(primary_hits));
    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);

    return digest;
}
