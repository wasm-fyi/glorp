#include "svt.h"
#include <math.h>
#include <wasm_simd128.h>

typedef struct {
    uint32_t vpage_id;
    uint32_t requests;
} FeedbackItem;

static void eval_surface_uv(int px, int py, int w, int h, int frame,
                            uint32_t *out_udim, float *out_u, float *out_v) {
    float nx = ((float)px + 0.5f) / (float)w;
    float ny = ((float)py + 0.5f) / (float)h;

    /* Perspective-like curved surface warp panning across the 2x2 UDIM atlas */
    float pan_x = 0.18f * sinf((float)frame * 0.72f);
    float pan_y = 0.16f * cosf((float)frame * 0.58f);
    float zoom = 1.35f + 0.35f * sinf((float)frame * 0.9f);

    float depth = 1.0f / (0.55f + 0.85f * ny);
    float wx = ((nx - 0.5f) * depth * zoom + 0.5f + pan_x) * 2.0f;
    float wy = ((ny - 0.25f) * depth * zoom + 0.35f + pan_y) * 2.0f;

    /* Wrap into [0, 2) x [0, 2) UDIM grid (4 UDIMs) */
    wx = fmodf(wx + 8.0f, 2.0f);
    wy = fmodf(wy + 8.0f, 2.0f);
    uint32_t ux = wx >= 1.0f ? 1u : 0u;
    uint32_t uy = wy >= 1.0f ? 1u : 0u;
    *out_udim = uy * 2u + ux;
    *out_u = wx - (float)ux;
    *out_v = wy - (float)uy;
}

uint64_t svt_run_streaming_frames(PageCacheManager *mgr, const VirtualBackingStore *store) {
    const int W = 128;
    const int H = 96;
    uint8_t *scratch = (uint8_t *)glorp_malloc(SVT_PAGE_BYTES);
    uint32_t *fb_hist = (uint32_t *)glorp_calloc(SVT_TOTAL_VPAGES, sizeof(uint32_t));
    FeedbackItem *items = (FeedbackItem *)glorp_malloc(SVT_TOTAL_VPAGES * sizeof(FeedbackItem));

    /* Pre-warm coarse mip-2 root pages for all 4 UDIMs so fallback is always valid */
    for (uint32_t u = 0; u < SVT_NUM_UDIMS; u++) {
        svt_cache_stream_page(mgr, store, svt_vpage_index(u, 2u, 0u, 0u), scratch);
    }
    svt_rebuild_indirection(mgr);

    uint64_t digest = glorp_fnv1a64_init();
    v128_t luma_weights = wasm_f32x4_make(0.2126f, 0.7152f, 0.0722f, 0.0f);

    for (int frame = 0; frame < 6; frame++) {
        for (uint32_t i = 0; i < SVT_TOTAL_VPAGES; i++) fb_hist[i] = 0u;

        /* Pass 1: Tile Feedback Analysis across 128x96 G-buffer */
        for (int py = 0; py < H; py++) {
            for (int px = 0; px < W; px++) {
                uint32_t udim = 0, udim_r = 0, udim_d = 0;
                float u, v, ur, vr, ud, vd;
                eval_surface_uv(px, py, W, H, frame, &udim, &u, &v);
                eval_surface_uv(px + 1, py, W, H, frame, &udim_r, &ur, &vr);
                eval_surface_uv(px, py + 1, W, H, frame, &udim_d, &ud, &vd);

                float du = (udim_r == udim) ? fabsf(ur - u) * 512.0f : 2.5f;
                float dv = (udim_d == udim) ? fabsf(vd - v) * 512.0f : 2.5f;
                float rho = du > dv ? du : dv;
                uint32_t mip = 0u;
                if (rho >= 3.2f) mip = 2u;
                else if (rho >= 1.6f) mip = 1u;

                uint32_t dim = 4u >> mip;
                uint32_t pg_x = (uint32_t)(u * (float)dim);
                uint32_t pg_y = (uint32_t)(v * (float)dim);
                if (pg_x >= dim) pg_x = dim - 1u;
                if (pg_y >= dim) pg_y = dim - 1u;

                uint32_t vp = svt_vpage_index(udim, mip, pg_x, pg_y);
                fb_hist[vp]++;
            }
        }

        /* Sort feedback histogram descending by request frequency & stream top-14 requested tiles */
        uint32_t n_req = 0;
        for (uint32_t i = 0; i < SVT_TOTAL_VPAGES; i++) {
            if (fb_hist[i] > 0u) {
                items[n_req].vpage_id = i;
                items[n_req].requests = fb_hist[i];
                n_req++;
            }
        }
        for (uint32_t i = 1; i < n_req; i++) {
            FeedbackItem key = items[i];
            int32_t j = (int32_t)i - 1;
            while (j >= 0 && items[j].requests < key.requests) {
                items[j + 1] = items[j];
                j--;
            }
            items[j + 1] = key;
        }
        uint32_t budget = n_req < 14u ? n_req : 14u;
        for (uint32_t i = 0; i < budget; i++) {
            svt_cache_stream_page(mgr, store, items[i].vpage_id, scratch);
        }
        svt_rebuild_indirection(mgr);

        /* Pass 2: MegaTexture shading using multi-memory indirection + relaxed_madd bilinear sampler */
        uint64_t frame_luma_acc = 0;
        for (int py = 0; py < H; py++) {
            for (int px = 0; px < W; px++) {
                uint32_t udim = 0, udim_r = 0, udim_d = 0;
                float u, v, ur, vr, ud, vd;
                eval_surface_uv(px, py, W, H, frame, &udim, &u, &v);
                eval_surface_uv(px + 1, py, W, H, frame, &udim_r, &ur, &vr);
                eval_surface_uv(px, py + 1, W, H, frame, &udim_d, &ud, &vd);

                float du = (udim_r == udim) ? fabsf(ur - u) * 512.0f : 2.5f;
                float dv = (udim_d == udim) ? fabsf(vd - v) * 512.0f : 2.5f;
                float rho = du > dv ? du : dv;
                uint32_t req_mip = 0u;
                if (rho >= 3.2f) req_mip = 2u;
                else if (rho >= 1.6f) req_mip = 1u;

                uint32_t req_dim = 4u >> req_mip;
                uint32_t pg_x = (uint32_t)(u * (float)req_dim);
                uint32_t pg_y = (uint32_t)(v * (float)req_dim);
                if (pg_x >= req_dim) pg_x = req_dim - 1u;
                if (pg_y >= req_dim) pg_y = req_dim - 1u;

                uint32_t indir = svt_lookup_indirection(udim, req_mip, pg_x, pg_y);
                uint32_t slot = indir & 0xFFu;
                uint32_t eff_mip = (indir >> 8) & 0xFu;

                uint32_t eff_dim = 4u >> eff_mip;
                float page_u = u * (float)eff_dim;
                float page_v = v * (float)eff_dim;
                float local_u = (page_u - floorf(page_u)) * 127.0f;
                float local_v = (page_v - floorf(page_v)) * 127.0f;
                int32_t ix = (int32_t)local_u;
                int32_t iy = (int32_t)local_v;
                float fx = local_u - (float)ix;
                float fy = local_v - (float)iy;

                uint32_t rgba = (uint32_t)svt_sample_bilinear((int32_t)slot, ix, iy, fx, fy);

                /* Relaxed SIMD dot lighting modulation */
                v128_t c = wasm_f32x4_make(
                    (float)(rgba & 0xFFu),
                    (float)((rgba >> 8) & 0xFFu),
                    (float)((rgba >> 16) & 0xFFu),
                    1.0f
                );
                float shade = 0.65f + 0.35f * sinf(((float)px * 0.04f + (float)py * 0.03f));
                v128_t lit = wasm_f32x4_relaxed_madd(c, wasm_f32x4_splat(shade), wasm_f32x4_splat(2.0f));
                v128_t prod = wasm_f32x4_mul(lit, luma_weights);
                float luma = wasm_f32x4_extract_lane(prod, 0)
                           + wasm_f32x4_extract_lane(prod, 1)
                           + wasm_f32x4_extract_lane(prod, 2);
                frame_luma_acc += (uint64_t)(luma * 16.0f);
                digest = glorp_fnv1a64_u64(digest, ((uint64_t)rgba << 8) | eff_mip);
            }
        }
        digest = glorp_fnv1a64_u64(digest, frame_luma_acc);
        digest = glorp_fnv1a64_u64(digest, n_req);
    }

    glorp_free(items);
    glorp_free(fb_hist);
    glorp_free(scratch);
    return digest;
}
