#include "klt.hpp"

namespace klt {

static inline float sample_bilinear(const ImageF& img, float x, float y) {
    if (x < 0.0f) x = 0.0f;
    if (y < 0.0f) y = 0.0f;
    if (x > static_cast<float>(img.w - 2)) x = static_cast<float>(img.w - 2);
    if (y > static_cast<float>(img.h - 2)) y = static_cast<float>(img.h - 2);

    int ix = static_cast<int>(x);
    int iy = static_cast<int>(y);
    float fx = x - static_cast<float>(ix);
    float fy = y - static_cast<float>(iy);

    const float* r0 = img.data + iy * img.w + ix;
    const float* r1 = r0 + img.w;
    float top = r0[0] * (1.0f - fx) + r0[1] * fx;
    float bot = r1[0] * (1.0f - fx) + r1[1] * fx;
    return top * (1.0f - fy) + bot * fy;
}

struct LkLevelState {
    const Pyramid* A;
    const Pyramid* B;
    float x0;
    float y0;
    float gx;
    float gy;
};

/* Recursive coarse-to-fine Lucas-Kanade refinement using guaranteed Wasm 3.0 tail-call */
__attribute__((noinline))
static bool lk_level_tail(LkLevelState st, int level, float& out_x, float& out_y) {
    const PyrLevel& pA = st.A->lvl[level];
    const PyrLevel& pB = st.B->lvl[level];
    const float scale = 1.0f / static_cast<float>(1 << level);
    const float ux = st.x0 * scale;
    const float uy = st.y0 * scale;

    if (ux < 2.0f || uy < 2.0f ||
        ux >= static_cast<float>(pA.img.w - 3) ||
        uy >= static_cast<float>(pA.img.h - 3)) {
        return false;
    }

    /* Extract 7x7 template patch + spatial gradient structure tensor G */
    alignas(16) float tpl[52] = {0.0f};
    alignas(16) float gxx_v[52] = {0.0f};
    alignas(16) float gyy_v[52] = {0.0f};
    alignas(16) float gxy_v[52] = {0.0f};

    float gxx = 0.0f, gyy = 0.0f, gxy = 0.0f;
    int k = 0;
    for (int dy = -kLkWinR; dy <= kLkWinR; ++dy) {
        for (int dx = -kLkWinR; dx <= kLkWinR; ++dx) {
            float sx = ux + static_cast<float>(dx);
            float sy = uy + static_cast<float>(dy);
            tpl[k] = sample_bilinear(pA.img, sx, sy);
            float ix = sample_bilinear(pA.ix, sx, sy);
            float iy = sample_bilinear(pA.iy, sx, sy);
            gxx_v[k] = ix;
            gyy_v[k] = iy;
            gxx += ix * ix;
            gyy += iy * iy;
            gxy += ix * iy;
            ++k;
        }
    }
    (void)gxy_v;

    float det = gxx * gyy - gxy * gxy;
    if (det < 1e-4f) {
        return false;
    }
    float inv_det = 1.0f / det;

    /* Iterative Gauss-Newton optical flow at this pyramid level */
    float vx = st.gx;
    float vy = st.gy;

    for (int iter = 0; iter < 8; ++iter) {
        alignas(16) float diff[52] = {0.0f};
        int idx = 0;
        for (int dy = -kLkWinR; dy <= kLkWinR; ++dy) {
            for (int dx = -kLkWinR; dx <= kLkWinR; ++dx) {
                float wx = ux + vx + static_cast<float>(dx);
                float wy = uy + vy + static_cast<float>(dy);
                diff[idx] = tpl[idx] - sample_bilinear(pB.img, wx, wy);
                ++idx;
            }
        }

        v128_t acc_bx = wasm_f32x4_splat(0.0f);
        v128_t acc_by = wasm_f32x4_splat(0.0f);
        for (int j = 0; j < 48; j += 4) {
            v128_t vd = wasm_v128_load(diff + j);
            v128_t vix = wasm_v128_load(gxx_v + j);
            v128_t viy = wasm_v128_load(gyy_v + j);
            acc_bx = wasm_f32x4_relaxed_madd(vd, vix, acc_bx);
            acc_by = wasm_f32x4_relaxed_madd(vd, viy, acc_by);
        }

        float bx_lanes[4], by_lanes[4];
        wasm_v128_store(bx_lanes, acc_bx);
        wasm_v128_store(by_lanes, acc_by);
        float bx = bx_lanes[0] + bx_lanes[1] + bx_lanes[2] + bx_lanes[3] + diff[48] * gxx_v[48];
        float by = by_lanes[0] + by_lanes[1] + by_lanes[2] + by_lanes[3] + diff[48] * gyy_v[48];

        float step_x = (gyy * bx - gxy * by) * inv_det;
        float step_y = (gxx * by - gxy * bx) * inv_det;
        vx += step_x;
        vy += step_y;

        if (step_x * step_x + step_y * step_y < 1e-4f) break;
    }

    if (level == 0) {
        out_x = st.x0 + vx;
        out_y = st.y0 + vy;
        return out_x >= 3.0f && out_y >= 3.0f &&
               out_x < static_cast<float>(pB.img.w - 3) &&
               out_y < static_cast<float>(pB.img.h - 3);
    }

    /* Propagate coarse flow guess to next finer pyramid level via tail call */
    st.gx = vx * 2.0f;
    st.gy = vy * 2.0f;
    [[clang::musttail]] return lk_level_tail(st, level - 1, out_x, out_y);
}

bool track_single_lk_fb(
    const Pyramid& prev,
    const Pyramid& curr,
    float x0,
    float y0,
    float& out_x1,
    float& out_y1,
    float& out_fb_err
) {
    LkLevelState fwd{ &prev, &curr, x0, y0, 0.0f, 0.0f };
    if (!lk_level_tail(fwd, kPyrLevels - 1, out_x1, out_y1)) {
        return false;
    }

    /* Backward validation: curr -> prev */
    float bx = 0.0f, by = 0.0f;
    LkLevelState bwd{ &curr, &prev, out_x1, out_y1, (x0 - out_x1) / 8.0f, (y0 - out_y1) / 8.0f };
    if (!lk_level_tail(bwd, kPyrLevels - 1, bx, by)) {
        return false;
    }

    float dx = bx - x0;
    float dy = by - y0;
    out_fb_err = sqrtf(dx * dx + dy * dy);
    return out_fb_err <= 1.25f;
}

} // namespace klt
