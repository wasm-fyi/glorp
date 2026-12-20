#include "tracer.hpp"
#include "glorp_shim.h"

void* operator new(size_t s) { return glorp_malloc(s); }
void operator delete(void* p) noexcept { glorp_free(p); }
void* operator new[](size_t s) { return glorp_malloc(s); }
void operator delete[](void* p) noexcept { glorp_free(p); }
void operator delete(void* p, size_t) noexcept { glorp_free(p); }
void operator delete[](void* p, size_t) noexcept { glorp_free(p); }

namespace {

struct ProbeResult {
    bool ok;
    uint64_t digest;
};

using ProbeFn = ProbeResult(*)(const Scene&, const QBVH&, const RenderResult&);

ProbeResult probe_qbvh_efficiency(const Scene& scene, const QBVH& qbvh, const RenderResult& rr) {
    uint64_t h = glorp_fnv1a64_init();
    h = glorp_fnv1a64_u64(h, scene.tri_count);
    h = glorp_fnv1a64_u64(h, scene.unique_verts);
    h = glorp_fnv1a64_u64(h, qbvh.node_count);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(qbvh.quad_sah_cost * 1000.0f));
    bool ok = scene.tri_count > 1500 &&
              qbvh.node_count > 100 &&
              qbvh.quad_sah_cost > 1.0f &&
              qbvh.quad_sah_cost < 120.0f &&
              rr.aabb_tests > 0;
    if (!ok) {
        return ProbeResult{false, 0xDEAD0001ULL};
    }
    return ProbeResult{true, h};
}

ProbeResult probe_render_coverage(const Scene& scene, const QBVH& qbvh, const RenderResult& rr) {
    (void)scene;
    (void)qbvh;
    uint64_t h = 0xCBF29CE484222325ULL;
    h = glorp_fnv1a64_u64(h, rr.primary_hits);
    h = glorp_fnv1a64_u64(h, rr.shadow_hits);
    h = glorp_fnv1a64_u64(h, rr.aabb_tests);
    h = glorp_fnv1a64_u64(h, rr.tri_tests);

    uint32_t pixels = rr.width * rr.height;
    uint64_t luma_sum = 0;
    for (uint32_t i = 0; i < pixels * 3; i += 3) {
        luma_sum += rr.rgb[i] + rr.rgb[i + 1] + rr.rgb[i + 2];
    }
    h = glorp_fnv1a64_u64(h, luma_sum);

    // Exercise sign-extension (int8_t -> int32_t) and saturating float-to-int
    int8_t signed_bias = (int8_t)((int32_t)(rr.primary_hits % 200u) - 100);
    int32_t ext_bias = (int32_t)signed_bias;
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)ext_bias);

    bool ok = rr.primary_hits > (pixels / 3) &&
              rr.shadow_hits > 100 &&
              luma_sum > 100000;
    return ProbeResult{ok, h};
}

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    Scene scene = build_scene_with_meshopt();
    QBVH qbvh = build_qbvh_sah(scene);
    RenderResult rr = render_qbvh_scene(scene, qbvh, 96, 96);

    ProbeFn probes[2] = {probe_qbvh_efficiency, probe_render_coverage};
    uint64_t acc = glorp_fnv1a64_init();
    for (int i = 0; i < 2; i++) {
        ProbeResult pr = probes[i](scene, qbvh, rr);
        if (!pr.ok) {
            return pr.digest ? pr.digest : (0xDEAD0001ULL + (uint64_t)i);
        }
        acc = glorp_fnv1a64_u64(acc, pr.digest);
    }

    acc = glorp_fnv1a64_bytes(acc, rr.rgb, rr.width * rr.height * 3);
    return acc;
}
