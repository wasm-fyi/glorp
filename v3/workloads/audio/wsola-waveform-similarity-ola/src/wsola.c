#include "wsola.h"
#include "glorp_shim.h"
#include <math.h>
#include <wasm_simd128.h>

void build_hann_window(float *win, int32_t len) {
    for (int32_t i = 0; i < len; ++i) {
        double phase = (2.0 * M_PI * (double)i) / (double)len;
        win[i] = (float)(0.5 * (1.0 - cos(phase)));
    }
}

/* Compute dot(a, b) and ||a||^2 simultaneously using relaxed_madd SIMD */
static void ncc_dot_and_energy_simd(const float *a, const float *b, int32_t len,
                                    float *out_dot, float *out_energy_a) {
    v128_t vdot = wasm_f32x4_splat(0.0f);
    v128_t vena = wasm_f32x4_splat(0.0f);
    int32_t i = 0;
    for (; i + 3 < len; i += 4) {
        v128_t va = wasm_v128_load(&a[i]);
        v128_t vb = wasm_v128_load(&b[i]);
        vdot = wasm_f32x4_relaxed_madd(va, vb, vdot);
        vena = wasm_f32x4_relaxed_madd(va, va, vena);
    }
    float d = wasm_f32x4_extract_lane(vdot, 0) + wasm_f32x4_extract_lane(vdot, 1)
            + wasm_f32x4_extract_lane(vdot, 2) + wasm_f32x4_extract_lane(vdot, 3);
    float e = wasm_f32x4_extract_lane(vena, 0) + wasm_f32x4_extract_lane(vena, 1)
            + wasm_f32x4_extract_lane(vena, 2) + wasm_f32x4_extract_lane(vena, 3);
    for (; i < len; ++i) {
        d += a[i] * b[i];
        e += a[i] * a[i];
    }
    *out_dot = d;
    *out_energy_a = e;
}

/* Tail-recursive WSOLA frame synthesis step using __attribute__((musttail)) */
static int32_t wsola_step_tail(WsolaState *st) {
    int32_t out_pos = st->out_pos;
    if (out_pos + st->win_len > st->out_cap) {
        return out_pos;
    }

    int32_t nominal = (int32_t)((double)(st->frame_idx * st->synth_hop) / (double)st->alpha);
    if (nominal + st->win_len >= st->in_len) {
        return out_pos;
    }

    int32_t best_pos = nominal;
    if (st->frame_idx > 0) {
        /* Natural continuation template from previous synthesis frame */
        int32_t nat_start = st->prev_src_pos + st->synth_hop;
        nat_start = wsola_guard_splice_exn(nat_start, st->win_len, st->in_len);
        const float *nat_ptr = &st->in_buf[nat_start];

        float nat_energy = 0.0f;
        float dummy_dot = 0.0f;
        ncc_dot_and_energy_simd(nat_ptr, nat_ptr, st->win_len, &dummy_dot, &nat_energy);
        float inv_sqrt_nat = 1.0f / sqrtf(nat_energy + 1e-8f);

        int32_t d_min = -st->search_rad;
        int32_t d_max = st->search_rad;
        if (nominal + d_min < 0) d_min = -nominal;
        if (nominal + d_max + st->win_len >= st->in_len) {
            d_max = st->in_len - st->win_len - 1 - nominal;
        }

        float best_ncc = -1e9f;
        /* Coarse stride 2 then fine +/- 2 search for high-speed NCC matching */
        for (int32_t d = d_min; d <= d_max; d += 2) {
            int32_t cand = nominal + d;
            float dot = 0.0f, eng = 0.0f;
            ncc_dot_and_energy_simd(&st->in_buf[cand], nat_ptr, st->win_len, &dot, &eng);
            float ncc = dot * inv_sqrt_nat / sqrtf(eng + 1e-8f);
            if (ncc > best_ncc) {
                best_ncc = ncc;
                best_pos = cand;
            }
        }
        int32_t fine_lo = best_pos - 2;
        int32_t fine_hi = best_pos + 2;
        for (int32_t cand = fine_lo; cand <= fine_hi; ++cand) {
            if (cand < nominal + d_min || cand > nominal + d_max) continue;
            float dot = 0.0f, eng = 0.0f;
            ncc_dot_and_energy_simd(&st->in_buf[cand], nat_ptr, st->win_len, &dot, &eng);
            float ncc = dot * inv_sqrt_nat / sqrtf(eng + 1e-8f);
            if (ncc > best_ncc) {
                best_ncc = ncc;
                best_pos = cand;
            }
        }
    }

    best_pos = wsola_guard_splice_exn(best_pos, st->win_len, st->in_len);

    /* Overlap-add windowed splice using relaxed_madd */
    const float *src = &st->in_buf[best_pos];
    float *dst = &st->out_buf[out_pos];
    const float *win = st->hann_win;
    for (int32_t i = 0; i < st->win_len; i += 4) {
        v128_t vs = wasm_v128_load(&src[i]);
        v128_t vw = wasm_v128_load(&win[i]);
        v128_t vd = wasm_v128_load(&dst[i]);
        wasm_v128_store(&dst[i], wasm_f32x4_relaxed_madd(vs, vw, vd));
    }

    st->prev_src_pos = best_pos;
    st->out_pos = out_pos + st->synth_hop;
    st->frame_idx += 1;
    st->splice_hash = glorp_fnv1a64_u64(st->splice_hash, (uint64_t)(uint32_t)best_pos);

    __attribute__((musttail)) return wsola_step_tail(st);
}

int32_t run_wsola(const float *in_buf, int32_t in_len, float *out_buf, int32_t out_cap,
                  float alpha, uint64_t *out_splice_hash) {
    const int32_t WIN_LEN = 512;
    const int32_t SYNTH_HOP = 256;
    const int32_t SEARCH_RAD = 160;

    float *win = (float *)glorp_malloc(sizeof(float) * WIN_LEN);
    build_hann_window(win, WIN_LEN);

    for (int32_t i = 0; i < out_cap; ++i) out_buf[i] = 0.0f;

    WsolaState st;
    st.in_buf = in_buf;
    st.in_len = in_len;
    st.out_buf = out_buf;
    st.out_cap = out_cap;
    st.hann_win = win;
    st.win_len = WIN_LEN;
    st.synth_hop = SYNTH_HOP;
    st.search_rad = SEARCH_RAD;
    st.alpha = alpha;
    st.frame_idx = 0;
    st.prev_src_pos = 0;
    st.out_pos = 0;
    st.splice_hash = glorp_fnv1a64_init();

    int32_t out_len = wsola_step_tail(&st);
    *out_splice_hash = st.splice_hash;
    glorp_free(win);
    return out_len;
}
