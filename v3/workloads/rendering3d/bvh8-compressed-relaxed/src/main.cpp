#include "tracer_relaxed.hpp"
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

    bvh8::Scene scene;
    bvh8::build_scene(&scene);

    bvh8::BVH2 bvh2;
    bvh8::build_sah_bvh2(scene, &bvh2);
    bvh8::compute_cwbvh_dp_costs(&bvh2);

    bvh8::CWBVH8 cwbvh;
    bvh8::build_cwbvh8(scene, bvh2, &cwbvh);

    bvh8::RenderOutput out;
    bvh8::render_frame_cwbvh8(scene, cwbvh, 112, 84, &out);

    // Hash the rendered RGBA framebuffer and BVH8 / traversal telemetry with real XXH64
    XXH64_state_t* st = XXH64_createState();
    XXH64_reset(st, 0xB8C0A55ED881D3A7ULL);
    XXH64_update(st, out.rgba, (size_t)out.width * out.height * 4);
    XXH64_update(st, &scene.stats, sizeof(scene.stats));
    XXH64_update(st, &cwbvh.stats, sizeof(cwbvh.stats));
    XXH64_update(st, &out.stats, sizeof(out.stats));
    uint64_t digest = XXH64_digest(st);
    XXH64_freeState(st);

    return digest;
}
