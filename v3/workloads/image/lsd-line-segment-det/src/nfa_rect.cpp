#include "lsd.hpp"

namespace lsd {

static double log_gamma_lanczos(double x) {
    static const double p[9] = {
        0.99999999999980993,
        676.5203681218851,
        -1259.1392167224028,
        771.32342877765313,
        -176.61502916214059,
        12.507343278686905,
        -0.13857109526572012,
        9.9843695780195716e-6,
        1.5056327351493116e-7
    };
    if (x < 0.5) {
        return log(static_cast<double>(kPi) / sin(static_cast<double>(kPi) * x)) - log_gamma_lanczos(1.0 - x);
    }
    x -= 1.0;
    double a = p[0];
    for (int i = 1; i < 9; ++i) a += p[i] / (x + static_cast<double>(i));
    double t = x + 7.5;
    return 0.5 * log(2.0 * static_cast<double>(kPi)) + (x + 0.5) * log(t) - t + log(a);
}

static double log_nfa_binom(int n, int k, double p, double log_nt) {
    static constexpr double kInvLn10 = 0.43429448190325182765;
    if (n == 0 || k == 0) return -log_nt;
    if (n == k) return -log_nt - static_cast<double>(n) * log10_d(p);

    double p_term = p / (1.0 - p);
    double log1p = log(1.0 - p);
    double bin_tail = 0.0;
    double tolerance = 0.1;

    double n_lg = log_gamma_lanczos(static_cast<double>(n + 1));
    double log_term = n_lg - log_gamma_lanczos(static_cast<double>(k + 1)) -
                      log_gamma_lanczos(static_cast<double>(n - k + 1)) +
                      static_cast<double>(k) * log(p) +
                      static_cast<double>(n - k) * log1p;
    double term = exp(log_term);
    if (term == 0.0) {
        if (static_cast<double>(k) > static_cast<double>(n) * p) {
            return -log_term * kInvLn10 - log_nt;
        }
        return -log_nt;
    }

    bin_tail = term;
    for (int i = k + 1; i <= n; ++i) {
        double bin_term = static_cast<double>(n - i + 1) / static_cast<double>(i);
        double mult_term = bin_term * p_term;
        term *= mult_term;
        bin_tail += term;
        if (bin_term < 1.0) {
            double err = term * ((1.0 - pow(mult_term, static_cast<double>(n - i + 1))) / (1.0 - mult_term) - 1.0);
            if (err < tolerance * fabs(-log10_d(bin_tail) - log_nt) * bin_tail * log(10.0)) break;
        }
    }
    return -log10_d(bin_tail) - log_nt;
}

double rect_nfa(const LsdRect& rect, const ImageF& angles, double log_nt) {
    const int w = angles.width;
    const int h = angles.height;

    double xs[4], ys[4];
    double half_w = 0.5 * static_cast<double>(rect.width);
    xs[0] = static_cast<double>(rect.x1) - static_cast<double>(rect.dy) * half_w;
    ys[0] = static_cast<double>(rect.y1) + static_cast<double>(rect.dx) * half_w;
    xs[1] = static_cast<double>(rect.x2) - static_cast<double>(rect.dy) * half_w;
    ys[1] = static_cast<double>(rect.y2) + static_cast<double>(rect.dx) * half_w;
    xs[2] = static_cast<double>(rect.x2) + static_cast<double>(rect.dy) * half_w;
    ys[2] = static_cast<double>(rect.y2) - static_cast<double>(rect.dx) * half_w;
    xs[3] = static_cast<double>(rect.x1) + static_cast<double>(rect.dy) * half_w;
    ys[3] = static_cast<double>(rect.y1) - static_cast<double>(rect.dx) * half_w;

    /* Find bounding box and scan rectangle interior via 4 half-plane cross products */
    int min_x = w, max_x = -1, min_y = h, max_y = -1;
    for (int i = 0; i < 4; ++i) {
        int ix = static_cast<int>(floor(xs[i]));
        int iy = static_cast<int>(floor(ys[i]));
        if (ix < min_x) min_x = ix;
        if (ix + 1 > max_x) max_x = ix + 1;
        if (iy < min_y) min_y = iy;
        if (iy + 1 > max_y) max_y = iy + 1;
    }
    if (min_x < 0) min_x = 0;
    if (min_y < 0) min_y = 0;
    if (max_x >= w) max_x = w - 1;
    if (max_y >= h) max_y = h - 1;

    const float len = sqrtf((rect.x2 - rect.x1) * (rect.x2 - rect.x1) +
                            (rect.y2 - rect.y1) * (rect.y2 - rect.y1));
    if (len < 1e-3f) return -log_nt;

    const v128_t vx1 = wasm_f32x4_splat(rect.x1);
    const v128_t vy1 = wasm_f32x4_splat(rect.y1);
    const v128_t vdx = wasm_f32x4_splat(rect.dx);
    const v128_t vdy = wasm_f32x4_splat(rect.dy);
    const v128_t vhalfw = wasm_f32x4_splat(0.5f * rect.width);
    const v128_t vlen = wasm_f32x4_splat(len);
    const v128_t vzero = wasm_f32x4_splat(0.0f);
    const v128_t voffs = wasm_f32x4_make(0.0f, 1.0f, 2.0f, 3.0f);

    int total_pts = 0;
    int aligned_pts = 0;

    for (int py = min_y; py <= max_y; ++py) {
        const float* ang_row = &angles.buf[static_cast<size_t>(py) * w];
        const v128_t vpy = wasm_f32x4_splat(static_cast<float>(py));
        const v128_t vry = wasm_f32x4_sub(vpy, vy1);

        int px = min_x;
        for (; px + 4 <= max_x + 1; px += 4) {
            v128_t vpx = wasm_f32x4_add(wasm_f32x4_splat(static_cast<float>(px)), voffs);
            v128_t vrx = wasm_f32x4_sub(vpx, vx1);

            /* Parallel projection along (dx, dy) and perpendicular projection */
            v128_t along = wasm_f32x4_relaxed_madd(vrx, vdx, wasm_f32x4_mul(vry, vdy));
            v128_t perp  = wasm_f32x4_sub(wasm_f32x4_mul(vry, vdx), wasm_f32x4_mul(vrx, vdy));
            v128_t aperp = wasm_f32x4_abs(perp);

            v128_t in_l = wasm_v128_and(wasm_f32x4_ge(along, vzero), wasm_f32x4_le(along, vlen));
            v128_t in_w = wasm_f32x4_le(aperp, vhalfw);
            int mask = wasm_i32x4_bitmask(wasm_v128_and(in_l, in_w));

            if (mask) {
                for (int k = 0; k < 4; ++k) {
                    if (mask & (1 << k)) {
                        ++total_pts;
                        float ang = ang_row[px + k];
                        if (ang != kNotDef && angle_diff(ang, rect.theta) <= rect.prec) {
                            ++aligned_pts;
                        }
                    }
                }
            }
        }
        for (; px <= max_x; ++px) {
            float rx = static_cast<float>(px) - rect.x1;
            float ry = static_cast<float>(py) - rect.y1;
            float along = rx * rect.dx + ry * rect.dy;
            float perp = ry * rect.dx - rx * rect.dy;
            if (along >= 0.0f && along <= len && fabsf(perp) <= 0.5f * rect.width) {
                ++total_pts;
                float ang = ang_row[px];
                if (ang != kNotDef && angle_diff(ang, rect.theta) <= rect.prec) {
                    ++aligned_pts;
                }
            }
        }
    }

    return log_nfa_binom(total_pts, aligned_pts, static_cast<double>(rect.p), log_nt);
}

static void copy_rect(LsdRect& dst, const LsdRect& src) {
    dst = src;
}

double rect_improve(LsdRect& rect, const ImageF& angles, double log_nt, double log_eps) {
    double log_nfa = rect_nfa(rect, angles, log_nt);
    if (log_nfa > log_eps) return log_nfa;

    LsdRect r;
    copy_rect(r, rect);

    /* Try finer precision values */
    for (int n = 0; n < 4; ++n) {
        r.p *= 0.5f;
        r.prec = r.p * kPi;
        double nfa_new = rect_nfa(r, angles, log_nt);
        if (nfa_new > log_nfa) {
            log_nfa = nfa_new;
            copy_rect(rect, r);
        }
    }
    if (log_nfa > log_eps) return log_nfa;

    /* Try reducing width */
    copy_rect(r, rect);
    double delta = 0.5;
    double delta2 = 0.25;
    for (int n = 0; n < 4; ++n) {
        if (r.width - delta >= 0.5f) {
            r.width -= static_cast<float>(delta);
            double nfa_new = rect_nfa(r, angles, log_nt);
            if (nfa_new > log_nfa) {
                copy_rect(rect, r);
                log_nfa = nfa_new;
            }
        }
        delta *= 0.5;
    }

    /* Try asymmetric one-sided trims */
    copy_rect(r, rect);
    for (int n = 0; n < 4; ++n) {
        if (r.width - delta2 >= 0.5f) {
            r.x1 += -r.dy * static_cast<float>(delta2 * 0.5);
            r.y1 += r.dx * static_cast<float>(delta2 * 0.5);
            r.x2 += -r.dy * static_cast<float>(delta2 * 0.5);
            r.y2 += r.dx * static_cast<float>(delta2 * 0.5);
            r.width -= static_cast<float>(delta2);
            double nfa_new = rect_nfa(r, angles, log_nt);
            if (nfa_new > log_nfa) {
                copy_rect(rect, r);
                log_nfa = nfa_new;
            }
        }
        delta2 *= 0.5;
    }

    return log_nfa;
}

LsdResult detect_lines_lsd(const ImageF& input, const LsdParams& params) {
    LsdResult res;
    ImageF blurred;
    gaussian_blur_relaxed(input, blurred, params.sigma_blur);

    const float prec = kPi * params.ang_th / 180.0f;
    const float p = params.ang_th / 180.0f;
    const float threshold = params.quant / sinf(prec);

    ImageF angles, modgrad;
    Buffer<uint8_t> used;
    BinIndex bins;
    compute_ll_angle_and_bins(blurred, threshold, angles, modgrad, used, bins, res.grad_energy);

    const int w = blurred.width;
    const int h = blurred.height;
    const double log_nt = 5.0 * (log10_d(static_cast<double>(w)) + log10_d(static_cast<double>(h))) * 0.5
                          + log10_d(11.0);
    const int min_reg_size = static_cast<int>(-log_nt / log10_d(static_cast<double>(p)));

    Buffer<PixelCoord> reg;
    reg.alloc(static_cast<size_t>(w) * h);
    const int max_segments = 2048;
    res.segments.alloc(max_segments);

    for (int b = kNumBins - 1; b >= 0; --b) {
        for (int32_t id = bins.head[b]; id != -1; id = bins.next[id]) {
            int sx = bins.coords[id].x;
            int sy = bins.coords[id].y;
            if (used[static_cast<size_t>(sy) * w + sx] != kNotUsed) continue;

            int reg_size = 0;
            float reg_angle = 0.0f;
            grow_region(angles, modgrad, used, sx, sy, prec, reg.data, w * h, reg_size, reg_angle);
            ++res.total_regions_grown;

            if (reg_size < min_reg_size) continue;

            LsdRect rect;
            fit_region_rect(reg.data, reg_size, modgrad, reg_angle, prec, p, rect);

            if (!refine_region(angles, modgrad, used, reg.data, reg_size, reg_angle, prec,
                               params.density_th, rect)) {
                ++res.rejected_density;
                continue;
            }

            double log_nfa = rect_improve(rect, angles, log_nt, static_cast<double>(params.log_eps));
            if (log_nfa <= static_cast<double>(params.log_eps)) {
                ++res.rejected_nfa;
                continue;
            }

            if (res.num_segments < max_segments) {
                res.segments[res.num_segments++] = {
                    rect.x1, rect.y1, rect.x2, rect.y2,
                    rect.width, rect.p, static_cast<float>(log_nfa)
                };
            }
        }
    }

    glorp_free(blurred.buf.data);
    glorp_free(angles.buf.data);
    glorp_free(modgrad.buf.data);
    glorp_free(used.data);
    glorp_free(bins.head.data);
    glorp_free(bins.next.data);
    glorp_free(bins.coords.data);
    glorp_free(reg.data);

    return res;
}

} // namespace lsd
