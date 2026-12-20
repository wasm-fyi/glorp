#include "msm.h"
#include "glorp_shim.h"

typedef struct {
    bool ok;
    uint64_t digest;
} ProbeResult;

typedef ProbeResult (*ProbeFn)(const MomentShadowMap *, const MsmRenderResult *);

static ProbeResult probe_moment_bounds(const MomentShadowMap *msm, const MsmRenderResult *rr) {
    (void)rr;
    uint64_t h = glorp_fnv1a64_init();
    // Analytic checks on Hamburger solver:
    // 1. Sharp occluder at z=0.35, fragment at z=0.60 -> occluded near 1.0
    Moment4 m_occ = {{0.35f, 0.35f * 0.35f, 0.35f * 0.35f * 0.35f, 0.35f * 0.35f * 0.35f * 0.35f}};
    float s_occ = hamburger_4moment_shadow(m_occ, 0.60f);

    // 2. Receiver at z=0.60, fragment at z=0.60 -> occluded near 0.0
    Moment4 m_lit = {{0.60f, 0.36f, 0.216f, 0.1296f}};
    float s_lit = hamburger_4moment_shadow(m_lit, 0.60f);

    // 3. 50/50 split between occluder z=0.30 and receiver z=0.70, fragment at z=0.55 -> ~0.5
    Moment4 m_pen = {{
        0.5f * (0.30f + 0.70f),
        0.5f * (0.09f + 0.49f),
        0.5f * (0.027f + 0.343f),
        0.5f * (0.0081f + 0.2401f)
    }};
    float s_pen = hamburger_4moment_shadow(m_pen, 0.55f);

    h = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(s_occ * 10000.0f));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(s_lit * 10000.0f));
    h = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(s_pen * 10000.0f));

    for (int i = 0; i < SM_SIZE * SM_SIZE; i += 61) {
        h = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(msm->mip0[i].b[0] * 10000.0f));
        h = glorp_fnv1a64_u64(h, (uint64_t)(int32_t)(msm->mip0[i].b[3] * 10000.0f));
    }

    bool ok = s_occ > 0.90f && s_lit < 0.10f && s_pen > 0.38f && s_pen < 0.62f;
    return (ProbeResult){ok, h};
}

static ProbeResult probe_scene_shadows(const MomentShadowMap *msm, const MsmRenderResult *rr) {
    (void)msm;
    uint64_t h = 0xCBF29CE484222325ULL;
    h = glorp_fnv1a64_u64(h, rr->umbra_pixels);
    h = glorp_fnv1a64_u64(h, rr->penumbra_pixels);
    h = glorp_fnv1a64_u64(h, rr->lit_pixels);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(rr->shadow_sum * 100.0));

    // Exercise sign-extension + saturating float-to-int
    int8_t s_diff = (int8_t)((int32_t)(rr->penumbra_pixels % 180u) - 90);
    h = glorp_fnv1a64_u64(h, (uint64_t)(int64_t)(int32_t)s_diff);

    bool ok = rr->umbra_pixels > 200 && rr->penumbra_pixels > 150 && rr->lit_pixels > 1500;
    return (ProbeResult){ok, h};
}

uint64_t benchmark(void) {
    glorp_heap_reset();

    MomentShadowMap msm = build_and_filter_msm();
    MsmRenderResult rr = render_msm_scene(&msm);

    ProbeFn probes[2] = {probe_moment_bounds, probe_scene_shadows};
    uint64_t acc = glorp_fnv1a64_init();
    for (int i = 0; i < 2; i++) {
        ProbeResult pr = probes[i](&msm, &rr);
        if (!pr.ok) {
            return 0xDEAD0001ULL + (uint64_t)i;
        }
        acc = glorp_fnv1a64_u64(acc, pr.digest);
    }

    acc = glorp_fnv1a64_bytes(acc, rr.rgb, VIEW_W * VIEW_H * 3);
    return acc;
}
