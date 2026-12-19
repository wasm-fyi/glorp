#include "nanovdb.h"

static inline bool ray_box_relaxed(Vec3 orig, Vec3 inv_dir, Vec3 bmin, Vec3 bmax, float* t_enter, float* t_exit) {
    v128_t vo = wasm_f32x4_make(orig.x, orig.y, orig.z, 0.0f);
    v128_t vi = wasm_f32x4_make(inv_dir.x, inv_dir.y, inv_dir.z, 0.0f);
    v128_t v0 = wasm_f32x4_make(bmin.x, bmin.y, bmin.z, 0.0f);
    v128_t v1 = wasm_f32x4_make(bmax.x, bmax.y, bmax.z, 0.0f);

    v128_t ta = wasm_f32x4_mul(wasm_f32x4_sub(v0, vo), vi);
    v128_t tb = wasm_f32x4_mul(wasm_f32x4_sub(v1, vo), vi);
    v128_t tlo = wasm_f32x4_relaxed_min(ta, tb);
    v128_t thi = wasm_f32x4_relaxed_max(ta, tb);

    float lo[4], hi[4];
    wasm_v128_store(lo, tlo);
    wasm_v128_store(hi, thi);

    float te = 0.0f;
    float tx = 1e20f;
    for (int i = 0; i < 3; ++i) {
        if (lo[i] > te) te = lo[i];
        if (hi[i] < tx) tx = hi[i];
    }
    *t_enter = te;
    *t_exit = tx;
    return te <= tx;
}

typedef struct {
    int32_t voxel[3];
    int32_t step[3];
    float t_next[3];
    float t_delta[3];
    float t;
    float t_max;
    int32_t dim;
    Vec3 orig;
    Vec3 inv_dir;
} HDDAState;

static inline void hdda_update_dim(HDDAState* h, int32_t dim) {
    h->dim = dim;
    int32_t mask = ~(dim - 1);
    for (int a = 0; a < 3; ++a) {
        int32_t v = h->voxel[a] & mask;
        int32_t boundary = v + (h->step[a] > 0 ? dim : 0);
        float orig_a = (a == 0) ? h->orig.x : ((a == 1) ? h->orig.y : h->orig.z);
        float inv_a = (a == 0) ? h->inv_dir.x : ((a == 1) ? h->inv_dir.y : h->inv_dir.z);
        float tn = ((float)boundary - orig_a) * inv_a;
        h->t_next[a] = isfinite(tn) ? tn : 1e20f;
        h->t_delta[a] = fabsf(inv_a) * (float)dim;
    }
}

static inline void hdda_init(HDDAState* h, Vec3 orig, Vec3 dir, Vec3 inv_dir, float t0, float t1, int32_t dim) {
    h->orig = orig;
    h->inv_dir = inv_dir;
    h->t = t0;
    h->t_max = t1;
    Vec3 p = vadd(orig, vscale(dir, t0 + 1e-4f));
    h->voxel[0] = (int32_t)floorf(p.x);
    h->voxel[1] = (int32_t)floorf(p.y);
    h->voxel[2] = (int32_t)floorf(p.z);
    h->step[0] = (dir.x >= 0.0f) ? 1 : -1;
    h->step[1] = (dir.y >= 0.0f) ? 1 : -1;
    h->step[2] = (dir.z >= 0.0f) ? 1 : -1;
    hdda_update_dim(h, dim);
}

static inline bool hdda_step(HDDAState* h) {
    int axis = 0;
    if (h->t_next[1] < h->t_next[0]) axis = 1;
    if (h->t_next[2] < h->t_next[axis]) axis = 2;

    float t_step = h->t_next[axis];
    if (t_step > h->t_max) {
        h->t = h->t_max;
        return false;
    }
    h->t = t_step;
    h->t_next[axis] += h->t_delta[axis];
    int32_t mask = ~(h->dim - 1);
    h->voxel[axis] = (h->voxel[axis] & mask) + h->step[axis] * h->dim;
    return true;
}

static float trace_shadow_transmittance(const NanoGrid* g, Vec3 pos, Vec3 light_dir, TraceStats* stats) {
    Vec3 inv_dir = v3(
        fabsf(light_dir.x) > 1e-7f ? 1.0f / light_dir.x : 1e7f,
        fabsf(light_dir.y) > 1e-7f ? 1.0f / light_dir.y : 1e7f,
        fabsf(light_dir.z) > 1e-7f ? 1.0f / light_dir.z : 1e7f
    );
    Vec3 bmin = v3((float)g->bbox_min[0], (float)g->bbox_min[1], (float)g->bbox_min[2]);
    Vec3 bmax = v3((float)g->bbox_max[0], (float)g->bbox_max[1], (float)g->bbox_max[2]);
    float te, tx;
    if (!ray_box_relaxed(pos, inv_dir, bmin, bmax, &te, &tx)) return 1.0f;

    stats->shadow_rays++;
    HDDAState h;
    hdda_init(&h, pos, light_dir, inv_dir, 0.25f, tx, 8);

    float trans = 1.0f;
    for (int iter = 0; iter < 160; ++iter) {
        int32_t dim = 1;
        float dens = 0.0f, temp = 0.0f;
        int32_t active = nanogrid_probe(g, h.voxel[0], h.voxel[1], h.voxel[2], &dim, &dens, &temp);
        if (dim != h.dim) hdda_update_dim(&h, dim);

        float t_prev = h.t;
        if (!hdda_step(&h)) break;
        float dt = h.t - t_prev;
        if (active && dens > 0.01f) {
            trans *= expf(-dens * dt * 0.14f);
            if (trans < 0.03f) return 0.0f;
        }
    }
    return trans;
}

static inline Vec3 blackbody_emission(float temp) {
    // Stylized physical blackbody ramp: dark red -> orange -> white-yellow core
    float t = clampf(temp, 0.0f, 1.0f);
    float r = clampf(t * 2.4f, 0.0f, 1.8f);
    float g = clampf((t - 0.22f) * 2.0f, 0.0f, 1.4f);
    float b = clampf((t - 0.55f) * 2.2f, 0.0f, 1.2f);
    return v3(r * 2.2f, g * 1.8f, b * 1.5f);
}

void hdda_trace_ray(const NanoGrid* g, Vec3 orig, Vec3 dir, Vec3 light_dir, Vec3* out_rgb, float* out_trans, TraceStats* stats) {
    Vec3 inv_dir = v3(
        fabsf(dir.x) > 1e-7f ? 1.0f / dir.x : (dir.x >= 0.0f ? 1e7f : -1e7f),
        fabsf(dir.y) > 1e-7f ? 1.0f / dir.y : (dir.y >= 0.0f ? 1e7f : -1e7f),
        fabsf(dir.z) > 1e-7f ? 1.0f / dir.z : (dir.z >= 0.0f ? 1e7f : -1e7f)
    );

    Vec3 bmin = v3((float)g->bbox_min[0], (float)g->bbox_min[1], (float)g->bbox_min[2]);
    Vec3 bmax = v3((float)g->bbox_max[0], (float)g->bbox_max[1], (float)g->bbox_max[2]);

    float te, tx;
    if (!ray_box_relaxed(orig, inv_dir, bmin, bmax, &te, &tx)) {
        *out_rgb = v3(0.0f, 0.0f, 0.0f);
        *out_trans = 1.0f;
        return;
    }

    stats->rays_cast++;
    HDDAState h;
    hdda_init(&h, orig, dir, inv_dir, te, tx, 8);

    // Henyey-Greenstein phase g=0.35
    float cos_theta = vdot(dir, light_dir);
    float g_hg = 0.35f;
    float denom = 1.0f + g_hg * g_hg - 2.0f * g_hg * cos_theta;
    float phase = (1.0f - g_hg * g_hg) / (4.0f * 3.14159265f * denom * sqrtf(denom));

    v128_t accum = wasm_f32x4_splat(0.0f);
    float trans = 1.0f;
    int step_budget = 320;

    while (step_budget-- > 0) {
        int32_t dim = 1;
        float dens = 0.0f, temp = 0.0f;
        int32_t active = nanogrid_probe(g, h.voxel[0], h.voxel[1], h.voxel[2], &dim, &dens, &temp);
        stats->hdda_steps++;

        if (dim != h.dim) hdda_update_dim(&h, dim);
        if (dim >= 128) stats->upper_skips++;
        else if (dim == 8) stats->lower_skips++;
        else if (!active) stats->leaf_skips++;

        float t_prev = h.t;
        if (!hdda_step(&h)) break;
        float dt = h.t - t_prev;

        if (active && dens > 0.01f && dt > 0.0f) {
            stats->voxel_evals++;
            float sigma_t = dens * 0.16f;
            float alpha = 1.0f - expf(-sigma_t * dt);
            Vec3 p = vadd(orig, vscale(dir, 0.5f * (t_prev + h.t)));
            float sh = trace_shadow_transmittance(g, p, light_dir, stats);

            Vec3 scatter = vscale(v3(0.85f, 0.88f, 0.94f), sh * phase * 8.5f + 0.22f);
            Vec3 emit = blackbody_emission(temp);
            Vec3 src_rad = vadd(scatter, emit);

            v128_t v_rad = wasm_f32x4_make(src_rad.x, src_rad.y, src_rad.z, 0.0f);
            v128_t v_w = wasm_f32x4_splat(trans * alpha);
            accum = wasm_f32x4_relaxed_madd(v_rad, v_w, accum);

            trans *= (1.0f - alpha);
            if (trans < 0.015f) break;
        }
    }

    float res[4];
    wasm_v128_store(res, accum);
    *out_rgb = v3(res[0], res[1], res[2]);
    *out_trans = trans;
}
