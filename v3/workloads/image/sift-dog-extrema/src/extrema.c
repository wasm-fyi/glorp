#include "sift.h"

/* Solve 3x3 symmetric system H * x = -g using exact determinant / cofactors */
static bool solve_3x3_sym(float dxx, float dxy, float dxs,
                          float dyy, float dys, float dss,
                          float gx, float gy, float gs,
                          float *ox, float *oy, float *os) {
    float c00 = dyy * dss - dys * dys;
    float c01 = -(dxy * dss - dys * dxs);
    float c02 = dxy * dys - dyy * dxs;
    float c11 = dxx * dss - dxs * dxs;
    float c12 = -(dxx * dys - dxy * dxs);
    float c22 = dxx * dyy - dxy * dxy;

    float det = dxx * c00 + dxy * c01 + dxs * c02;
    if (fabsf(det) < 1e-10f) return false;

    float inv_det = -1.0f / det;
    *ox = (c00 * gx + c01 * gy + c02 * gs) * inv_det;
    *oy = (c01 * gx + c11 * gy + c12 * gs) * inv_det;
    *os = (c02 * gx + c12 * gy + c22 * gs) * inv_det;
    return true;
}

static inline float dog_at(const SiftOctave *oct, int s, int x, int y) {
    return oct->dog[s].data[(size_t)y * (size_t)oct->width + (size_t)x];
}

/* Lowe (2004) iterative 3D quadratic Taylor sub-pixel extrema localization + Hessian edge filter */
static bool refine_extremum(const SiftOctave *oct, int o, int s, int x, int y,
                            float contrast_thresh, float edge_ratio,
                            SiftFeatureSet *fs, SiftKeypoint *out_kp) {
    const int w = oct->width;
    const int h = oct->height;
    float ox = 0.0f, oy = 0.0f, os = 0.0f;
    bool converged = false;

    for (int iter = 0; iter < 5; iter++) {
        if (x < 2 || x >= w - 2 || y < 2 || y >= h - 2 || s < 1 || s >= SIFT_DOG_LAYERS - 1) {
            fs->rejected_interp++;
            return false;
        }

        float v = dog_at(oct, s, x, y);
        float gx = 0.5f * (dog_at(oct, s, x + 1, y) - dog_at(oct, s, x - 1, y));
        float gy = 0.5f * (dog_at(oct, s, x, y + 1) - dog_at(oct, s, x, y - 1));
        float gs = 0.5f * (dog_at(oct, s + 1, x, y) - dog_at(oct, s - 1, x, y));

        float dxx = dog_at(oct, s, x + 1, y) + dog_at(oct, s, x - 1, y) - 2.0f * v;
        float dyy = dog_at(oct, s, x, y + 1) + dog_at(oct, s, x, y - 1) - 2.0f * v;
        float dss = dog_at(oct, s + 1, x, y) + dog_at(oct, s - 1, x, y) - 2.0f * v;

        float dxy = 0.25f * (dog_at(oct, s, x + 1, y + 1) - dog_at(oct, s, x - 1, y + 1)
                           - dog_at(oct, s, x + 1, y - 1) + dog_at(oct, s, x - 1, y - 1));
        float dxs = 0.25f * (dog_at(oct, s + 1, x + 1, y) - dog_at(oct, s + 1, x - 1, y)
                           - dog_at(oct, s - 1, x + 1, y) + dog_at(oct, s - 1, x - 1, y));
        float dys = 0.25f * (dog_at(oct, s + 1, x, y + 1) - dog_at(oct, s + 1, x, y - 1)
                           - dog_at(oct, s - 1, x, y + 1) + dog_at(oct, s - 1, x, y - 1));

        if (!solve_3x3_sym(dxx, dxy, dxs, dyy, dys, dss, gx, gy, gs, &ox, &oy, &os)) {
            fs->rejected_interp++;
            return false;
        }

        if (fabsf(ox) < 0.5f && fabsf(oy) < 0.5f && fabsf(os) < 0.5f) {
            /* Contrast check on refined extremum */
            float contr = v + 0.5f * (gx * ox + gy * oy + gs * os);
            if (fabsf(contr) < contrast_thresh) {
                fs->rejected_contrast++;
                return false;
            }

            /* Principal curvature / Hessian edge response rejection */
            float tr = dxx + dyy;
            float det = dxx * dyy - dxy * dxy;
            float r_thresh = (edge_ratio + 1.0f) * (edge_ratio + 1.0f) / edge_ratio;
            if (det <= 0.0f || (tr * tr) >= r_thresh * det) {
                fs->rejected_edge++;
                return false;
            }

            float oct_scale = (float)(1 << o);
            float sigma_local = 1.6f * expf((((float)s + os) / (float)SIFT_INTERVALS) * 0.69314718056f);

            out_kp->octave = o;
            out_kp->layer = sift_clampi(s, 1, SIFT_INTERVALS);
            out_kp->oct_x = (float)x + ox;
            out_kp->oct_y = (float)y + oy;
            out_kp->x = out_kp->oct_x * oct_scale;
            out_kp->y = out_kp->oct_y * oct_scale;
            out_kp->oct_sigma = sigma_local;
            out_kp->sigma = sigma_local * oct_scale;
            out_kp->angle = 0.0f;
            out_kp->response = fabsf(contr);
            converged = true;
            break;
        }

        if (ox > 0.5f) x++;
        else if (ox < -0.5f) x--;
        if (oy > 0.5f) y++;
        else if (oy < -0.5f) y--;
        if (os > 0.5f) s++;
        else if (os < -0.5f) s--;
    }

    if (!converged) {
        fs->rejected_interp++;
    }
    return converged;
}

void sift_detect_extrema(const SiftPyramid *pyr, SiftFeatureSet *fs) {
    const float prelim_thresh = 0.5f * (0.03f / (float)SIFT_INTERVALS);
    const float contrast_thresh = 0.03f / (float)SIFT_INTERVALS;
    const float edge_ratio = 10.0f;

    const v128_t v_prelim = wasm_f32x4_splat(prelim_thresh);

    for (int o = 0; o < pyr->num_octaves; o++) {
        const SiftOctave *oct = &pyr->octaves[o];
        int w = oct->width;
        int h = oct->height;
        if (w < 8 || h < 8) continue;

        for (int s = 1; s <= SIFT_INTERVALS; s++) {
            const float *dm = oct->dog[s - 1].data;
            const float *d0 = oct->dog[s].data;
            const float *dp = oct->dog[s + 1].data;

            for (int y = 2; y < h - 2; y++) {
                size_t rm = (size_t)(y - 1) * (size_t)w;
                size_t r0 = (size_t)y * (size_t)w;
                size_t rp = (size_t)(y + 1) * (size_t)w;

                int x = 2;
                for (; x + 4 <= w - 2; x += 4) {
                    v128_t vc = wasm_v128_load(d0 + r0 + x);
                    v128_t vabs = wasm_f32x4_abs(vc);
                    v128_t above = wasm_f32x4_gt(vabs, v_prelim);
                    if (!wasm_v128_any_true(above)) continue;

                    /* Compute 26-neighbor min & max envelopes in parallel using Relaxed SIMD */
                    v128_t vmin = wasm_f32x4_splat(1e30f);
                    v128_t vmax = wasm_f32x4_splat(-1e30f);

                    const float *layers[3] = { dm, d0, dp };
                    const size_t rows[3] = { rm, r0, rp };

                    for (int ls = 0; ls < 3; ls++) {
                        for (int lr = 0; lr < 3; lr++) {
                            for (int dx = -1; dx <= 1; dx++) {
                                if (ls == 1 && lr == 1 && dx == 0) continue;
                                v128_t vn = wasm_v128_load(layers[ls] + rows[lr] + (size_t)(x + dx));
                                vmin = wasm_f32x4_relaxed_min(vmin, vn);
                                vmax = wasm_f32x4_relaxed_max(vmax, vn);
                            }
                        }
                    }

                    v128_t is_max = wasm_v128_and(wasm_f32x4_gt(vc, v_prelim), wasm_f32x4_gt(vc, vmax));
                    v128_t is_min = wasm_v128_and(wasm_f32x4_lt(vc, wasm_f32x4_neg(v_prelim)), wasm_f32x4_lt(vc, vmin));
                    v128_t is_ext = wasm_v128_or(is_max, is_min);
                    int mask = wasm_i32x4_bitmask(is_ext);
                    if (!mask) continue;

                    for (int lane = 0; lane < 4; lane++) {
                        if ((mask & (1 << lane)) == 0) continue;
                        fs->raw_extrema++;
                        if (fs->count >= fs->capacity) continue;
                        SiftKeypoint kp;
                        if (refine_extremum(oct, o, s, x + lane, y, contrast_thresh, edge_ratio, fs, &kp)) {
                            fs->kps[fs->count++] = kp;
                        }
                    }
                }

                /* Scalar tail */
                for (; x < w - 2; x++) {
                    float c = d0[r0 + x];
                    if (fabsf(c) <= prelim_thresh) continue;
                    bool is_hi = c > 0.0f;
                    bool ok = true;
                    const float *layers[3] = { dm, d0, dp };
                    const size_t rows[3] = { rm, r0, rp };
                    for (int ls = 0; ls < 3 && ok; ls++) {
                        for (int lr = 0; lr < 3 && ok; lr++) {
                            for (int dx = -1; dx <= 1; dx++) {
                                if (ls == 1 && lr == 1 && dx == 0) continue;
                                float nv = layers[ls][rows[lr] + (size_t)(x + dx)];
                                if (is_hi ? (c <= nv) : (c >= nv)) {
                                    ok = false;
                                    break;
                                }
                            }
                        }
                    }
                    if (ok) {
                        fs->raw_extrema++;
                        if (fs->count < fs->capacity) {
                            SiftKeypoint kp;
                            if (refine_extremum(oct, o, s, x, y, contrast_thresh, edge_ratio, fs, &kp)) {
                                fs->kps[fs->count++] = kp;
                            }
                        }
                    }
                }
            }
        }
    }
}
