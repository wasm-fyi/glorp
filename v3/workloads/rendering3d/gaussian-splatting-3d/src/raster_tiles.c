#include "gs_types.h"
#include <wasm_simd128.h>
#include <math.h>

// Fast deterministic vectorized exp(x) for x in [-16.0, 0.0] using Wasm 3.0 relaxed-SIMD FMA
// Accuracy: < 1e-4 relative error across the full Gaussian splat falloff range.
static inline v128_t exp_f32x4_neg_relaxed(v128_t x) {
    // Clamp to [-16.0, 0.0] so no overflow/underflow/NaN ever occurs
    v128_t xc = wasm_f32x4_relaxed_max(wasm_f32x4_splat(-16.0f),
                wasm_f32x4_relaxed_min(wasm_f32x4_splat(0.0f), x));

    // x = k * ln(2) + r, where k = floor(x / ln(2) + 0.5) in [-23, 0]
    const v128_t inv_ln2 = wasm_f32x4_splat(1.44269504089f);
    const v128_t ln2_hi  = wasm_f32x4_splat(0.69314718246f);

    v128_t z = wasm_f32x4_mul(xc, inv_ln2);
    v128_t kf = wasm_f32x4_floor(wasm_f32x4_add(z, wasm_f32x4_splat(0.5f)));
    v128_t r  = wasm_f32x4_relaxed_nmadd(kf, ln2_hi, xc); // r = xc - kf * ln2

    // Degree-4 minimax Taylor polynomial for exp(r) on [-ln2/2, ln2/2] via relaxed FMA
    v128_t p = wasm_f32x4_splat(0.041666668f);
    p = wasm_f32x4_relaxed_madd(p, r, wasm_f32x4_splat(0.166666672f));
    p = wasm_f32x4_relaxed_madd(p, r, wasm_f32x4_splat(0.500000000f));
    p = wasm_f32x4_relaxed_madd(p, r, wasm_f32x4_splat(1.000000000f));
    p = wasm_f32x4_relaxed_madd(p, r, wasm_f32x4_splat(1.000000000f));

    // Reconstruct 2^k via IEEE-754 exponent shift (k in [-24, 0], so k + 127 in [103, 127])
    v128_t ki = wasm_i32x4_relaxed_trunc_f32x4(kf);
    v128_t pow2_bits = wasm_i32x4_shl(wasm_i32x4_add(ki, wasm_i32x4_splat(127)), 23);
    return wasm_f32x4_mul(p, pow2_bits);
}

static inline uint8_t to_srgb_u8(float x) {
    if (x <= 0.0f) return 0;
    // ACES filmic tonemap + sRGB gamma approximation
    float num = x * (2.51f * x + 0.03f);
    float den = x * (2.43f * x + 0.59f) + 0.14f;
    float y = num / den;
    if (y > 1.0f) y = 1.0f;
    y = sqrtf(y);
    int v = (int)(y * 255.0f + 0.5f);
    if (v < 0) v = 0;
    if (v > 255) v = 255;
    return (uint8_t)v;
}

typedef struct {
    const ProjectedSplat *splats;
    const TileKey *sorted_keys;
    const TileRange *ranges;
    const Camera *cam;
    uint8_t *rgba_out;
    RenderStats *stats;
    uint32_t total_tiles;
} RasterCtx;

// Tail-recursive 16x16 tile rasterizer using 4-pixel-wide relaxed-SIMD front-to-back compositing
static void raster_tile_tail(const RasterCtx *ctx, uint32_t tile_id) {
    if (tile_id >= ctx->total_tiles) {
        return;
    }

    const Camera *cam = ctx->cam;
    uint32_t tx = tile_id % cam->tiles_x;
    uint32_t ty = tile_id / cam->tiles_x;
    uint32_t px0 = tx * GS_TILE_SIZE;
    uint32_t py0 = ty * GS_TILE_SIZE;

    TileRange rng = ctx->ranges[tile_id];
    uint32_t n_splats = rng.end - rng.start;

    // 16x16 tile local RGB + Transmittance state (4 horizontal SIMD quads per row)
    float tile_r[256], tile_g[256], tile_b[256], tile_T[256];
    for (uint32_t i = 0; i < 256u; ++i) {
        tile_r[i] = 0.0f;
        tile_g[i] = 0.0f;
        tile_b[i] = 0.0f;
        tile_T[i] = 1.0f;
    }

    const v128_t v_offsets = wasm_f32x4_make(0.5f, 1.5f, 2.5f, 3.5f);
    const v128_t v_zero    = wasm_f32x4_splat(0.0f);
    const v128_t v_one     = wasm_f32x4_splat(1.0f);
    const v128_t v_neg_half = wasm_f32x4_splat(-0.5f);
    const v128_t v_alpha_max = wasm_f32x4_splat(0.99f);
    const v128_t v_alpha_min = wasm_f32x4_splat(1.0f / 255.0f);
    const v128_t v_t_eps     = wasm_f32x4_splat(0.0005f);

    uint64_t early_quads = 0;
    uint64_t eval_quads = 0;

    if (n_splats > 0u) {
        for (uint32_t ly = 0; ly < GS_TILE_SIZE; ++ly) {
            uint32_t py = py0 + ly;
            if (py >= cam->height) break;
            float fy = (float)py + 0.5f;

            for (uint32_t qx = 0; qx < GS_TILE_SIZE; qx += 4u) {
                uint32_t px = px0 + qx;
                if (px >= cam->width) break;

                v128_t vpx = wasm_f32x4_add(wasm_f32x4_splat((float)px), v_offsets);
                v128_t acc_r = v_zero;
                v128_t acc_g = v_zero;
                v128_t acc_b = v_zero;
                v128_t vT    = v_one;

                for (uint32_t k = rng.start; k < rng.end; ++k) {
                    const ProjectedSplat *sp = &ctx->splats[ctx->sorted_keys[k].splat_idx];

                    // Quick vertical bounding box reject
                    float dy = fy - sp->sy;
                    if (fabsf(dy) > sp->radius) continue;

                    eval_quads++;
                    v128_t dx = wasm_f32x4_sub(vpx, wasm_f32x4_splat(sp->sx));
                    v128_t va = wasm_f32x4_splat(sp->conic_a);
                    v128_t vb = wasm_f32x4_splat(sp->conic_b * dy);
                    v128_t vc_dy2 = wasm_f32x4_splat(sp->conic_c * dy * dy);

                    // power = -0.5 * (a*dx^2 + c*dy^2) - (b*dy)*dx
                    v128_t quad = wasm_f32x4_relaxed_madd(va, wasm_f32x4_mul(dx, dx), vc_dy2);
                    v128_t power = wasm_f32x4_relaxed_nmadd(vb, dx, wasm_f32x4_mul(v_neg_half, quad));

                    // Only lanes with power in [-12, 0] contribute
                    v128_t valid_pow = wasm_v128_and(
                        wasm_f32x4_le(power, v_zero),
                        wasm_f32x4_gt(power, wasm_f32x4_splat(-12.0f)));
                    if (!wasm_v128_any_true(valid_pow)) continue;

                    v128_t gval = exp_f32x4_neg_relaxed(power);
                    v128_t raw_alpha = wasm_f32x4_mul(wasm_f32x4_splat(sp->opacity), gval);
                    v128_t alpha = wasm_f32x4_relaxed_min(v_alpha_max, raw_alpha);

                    v128_t active = wasm_v128_and(valid_pow, wasm_f32x4_ge(alpha, v_alpha_min));
                    alpha = wasm_i32x4_relaxed_laneselect(alpha, v_zero, active);

                    // Front-to-back compositing: C += (T * alpha) * rgb; T *= (1 - alpha)
                    v128_t weight = wasm_f32x4_mul(vT, alpha);
                    acc_r = wasm_f32x4_relaxed_madd(weight, wasm_f32x4_splat(sp->r), acc_r);
                    acc_g = wasm_f32x4_relaxed_madd(weight, wasm_f32x4_splat(sp->g), acc_g);
                    acc_b = wasm_f32x4_relaxed_madd(weight, wasm_f32x4_splat(sp->b), acc_b);
                    vT = wasm_f32x4_relaxed_nmadd(vT, alpha, vT); // vT = vT - vT * alpha

                    // Early transmittance termination when all 4 pixels in quad are opaque
                    v128_t alive = wasm_f32x4_gt(vT, v_t_eps);
                    if (!wasm_v128_any_true(alive)) {
                        early_quads++;
                        break;
                    }
                }

                uint32_t idx = ly * GS_TILE_SIZE + qx;
                wasm_v128_store(&tile_r[idx], acc_r);
                wasm_v128_store(&tile_g[idx], acc_g);
                wasm_v128_store(&tile_b[idx], acc_b);
                wasm_v128_store(&tile_T[idx], vT);
            }
        }
    }

    ctx->stats->early_terminated_quads += early_quads;
    ctx->stats->splat_quad_evals += eval_quads;

    // Composite against atmospheric background gradient and write RGBA8 pixels
    for (uint32_t ly = 0; ly < GS_TILE_SIZE; ++ly) {
        uint32_t py = py0 + ly;
        if (py >= cam->height) break;
        float bg_t = (float)py / (float)cam->height;
        float bg_r = 0.05f + 0.08f * bg_t;
        float bg_g = 0.08f + 0.11f * bg_t;
        float bg_b = 0.16f + 0.12f * bg_t;

        for (uint32_t lx = 0; lx < GS_TILE_SIZE; ++lx) {
            uint32_t px = px0 + lx;
            if (px >= cam->width) break;
            uint32_t ti = ly * GS_TILE_SIZE + lx;
            float T = tile_T[ti];
            float fr = tile_r[ti] + T * bg_r;
            float fg = tile_g[ti] + T * bg_g;
            float fb = tile_b[ti] + T * bg_b;

            size_t out_i = ((size_t)py * cam->width + px) * 4u;
            ctx->rgba_out[out_i + 0u] = to_srgb_u8(fr);
            ctx->rgba_out[out_i + 1u] = to_srgb_u8(fg);
            ctx->rgba_out[out_i + 2u] = to_srgb_u8(fb);
            ctx->rgba_out[out_i + 3u] = 255u;
        }
    }

    __attribute__((musttail)) return raster_tile_tail(ctx, tile_id + 1u);
}

void gs_rasterize_tiles_relaxed(
    const ProjectedSplat *splats,
    const TileKey *sorted_keys,
    const TileRange *ranges,
    const Camera *cam,
    uint8_t *rgba_out,
    RenderStats *stats) {

    RasterCtx ctx;
    ctx.splats = splats;
    ctx.sorted_keys = sorted_keys;
    ctx.ranges = ranges;
    ctx.cam = cam;
    ctx.rgba_out = rgba_out;
    ctx.stats = stats;
    ctx.total_tiles = cam->tiles_x * cam->tiles_y;
    raster_tile_tail(&ctx, 0u);
}
