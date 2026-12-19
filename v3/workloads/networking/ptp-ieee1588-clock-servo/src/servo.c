#include "ptp.h"

void ptp_servo_init(ptp_servo_t *s, double kp, double ki) {
    memset(s, 0, sizeof(*s));
    s->kp = kp;
    s->ki = ki;
}

__attribute__((noinline))
servo_step_t ptp_servo_update(ptp_servo_t *s,
                              int64_t t1_ns, int64_t t2_ns,
                              int64_t t3_ns, int64_t t4_ns) {
    // IEEE 1588 two-step:
    //   t_ms = t2 - t1 = path_delay + offset
    //   t_sm = t4 - t3 = path_delay - offset
    //   offset = (t_ms - t_sm) / 2,  mean_path_delay = (t_ms + t_sm) / 2
    double t_ms = (double)(t2_ns - t1_ns);
    double t_sm = (double)(t4_ns - t3_ns);
    double raw_off = 0.5 * (t_ms - t_sm);
    double raw_del = 0.5 * (t_ms + t_sm);

    // Record 4-sample window and compute relaxed SIMD clipped mean / spike suppression
    s->hist_off[s->hist_pos & 3u] = (float)raw_off;
    s->hist_pos++;

    v128_t hv = wasm_v128_load(s->hist_off);
    v128_t lo_bound = wasm_f32x4_splat(-50000.0f);
    v128_t hi_bound = wasm_f32x4_splat(50000.0f);
    v128_t clamped = wasm_f32x4_relaxed_min(wasm_f32x4_relaxed_max(hv, lo_bound), hi_bound);
    v128_t scaled = wasm_f32x4_relaxed_madd(clamped, wasm_f32x4_splat(0.25f), wasm_f32x4_splat(0.0f));
    v128_t dac_vec = wasm_i32x4_relaxed_trunc_f32x4(scaled);
    int32_t dac_sum = wasm_i32x4_extract_lane(dac_vec, 0) +
                      wasm_i32x4_extract_lane(dac_vec, 1) +
                      wasm_i32x4_extract_lane(dac_vec, 2) +
                      wasm_i32x4_extract_lane(dac_vec, 3);

    // Dual-lane f64x2 EWMA smoothing using relaxed FMA:
    //   lane 0 = offset_ewma_ns, lane 1 = delay_ewma_ns
    v128_t prev = wasm_f64x2_make(s->offset_ewma_ns, s->delay_ewma_ns);
    v128_t cur  = wasm_f64x2_make(raw_off, raw_del);
    v128_t alpha = wasm_f64x2_splat(0.25);
    v128_t one_minus_a = wasm_f64x2_splat(0.75);
    v128_t ewma = wasm_f64x2_relaxed_madd(cur, alpha, wasm_f64x2_mul(prev, one_minus_a));
    s->offset_ewma_ns = wasm_f64x2_extract_lane(ewma, 0);
    s->delay_ewma_ns  = wasm_f64x2_extract_lane(ewma, 1);

    // PI frequency controller using f64x2 relaxed FMA:
    //   lane 0: integral += ki * offset
    //   lane 1: freq = integral + kp * offset
    v128_t gains = wasm_f64x2_make(s->ki, s->kp);
    v128_t offs  = wasm_f64x2_splat(s->offset_ewma_ns);
    v128_t base_i = wasm_f64x2_splat(s->integral_ppb);
    v128_t pi_out = wasm_f64x2_relaxed_madd(gains, offs, base_i);

    double new_int = wasm_f64x2_extract_lane(pi_out, 0);
    // Clamp integral windup to +/- 500,000 ppb (500 ppm)
    if (new_int > 500000.0) new_int = 500000.0;
    if (new_int < -500000.0) new_int = -500000.0;
    s->integral_ppb = new_int;

    double freq = new_int + s->kp * s->offset_ewma_ns;
    if (freq > 500000.0) freq = 500000.0;
    if (freq < -500000.0) freq = -500000.0;
    s->freq_ppb = freq;

    double abs_off = s->offset_ewma_ns < 0.0 ? -s->offset_ewma_ns : s->offset_ewma_ns;
    if (abs_off < 80.0) {
        s->lock_streak++;
        if (s->lock_streak >= 8u) s->locked = true;
    } else {
        s->lock_streak = 0u;
        s->locked = false;
    }

    servo_step_t out;
    out.offset_ns = (int64_t)s->offset_ewma_ns;
    out.freq_ppb  = (int32_t)s->freq_ppb;
    out.dac_step  = dac_sum;
    return out;
}
