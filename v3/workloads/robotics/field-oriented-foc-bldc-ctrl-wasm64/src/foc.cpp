#include "foc.hpp"

namespace foc {

void foc_init(FocController& ctrl) {
    init_trig_lut(ctrl.trig);

    // Current d/q PI gains tuned for fast 20 kHz inner loop without oscillation
    ctrl.pi_d.kp_q12 = 3400;     // ~0.83 pu/pu
    ctrl.pi_d.ki_dt_q15 = 1280;  // ~0.039 pu/tick
    ctrl.pi_d.integral = 0;
    ctrl.pi_d.out_min = -Q15_V_CIRCLE_MAX;
    ctrl.pi_d.out_max = Q15_V_CIRCLE_MAX;

    ctrl.pi_q.kp_q12 = 3400;
    ctrl.pi_q.ki_dt_q15 = 1280;
    ctrl.pi_q.integral = 0;
    ctrl.pi_q.out_min = -Q15_V_CIRCLE_MAX;
    ctrl.pi_q.out_max = Q15_V_CIRCLE_MAX;

    ctrl.pi_vel.kp_q12 = 6144;   // 1.5
    ctrl.pi_vel.ki_dt_q15 = 240;
    ctrl.pi_vel.integral = 0;
    ctrl.pi_vel.out_min = -24576; // +/- 0.75 pu current
    ctrl.pi_vel.out_max = 24576;

    ctrl.id_meas = 0;
    ctrl.iq_meas = 0;
    ctrl.vd_cmd = 0;
    ctrl.vq_cmd = 0;
    ctrl.iq_ref = 0;
}

AlphaBetaQ15 clarke_q15(q15_t ia, q15_t ib) {
    AlphaBetaQ15 ab;
    ab.alpha = ia;
    // ibeta = (ia + 2*ib) / sqrt(3)
    q31_t sum = static_cast<q31_t>(ia) + 2 * static_cast<q31_t>(ib);
    q31_t prod = sum * static_cast<q31_t>(Q15_INV_SQRT3);
    ab.beta = sat_q15((prod + 16384) >> 15);
    return ab;
}

DqQ15 park_q15(AlphaBetaQ15 ab, q15_t sin_th, q15_t cos_th) {
    DqQ15 dq;
    q31_t a = ab.alpha;
    q31_t b = ab.beta;
    q31_t s = sin_th;
    q31_t c = cos_th;
    dq.d = sat_q15((a * c + b * s + 16384) >> 15);
    dq.q = sat_q15((-a * s + b * c + 16384) >> 15);
    return dq;
}

AlphaBetaQ15 inv_park_q15(DqQ15 dq, q15_t sin_th, q15_t cos_th) {
    AlphaBetaQ15 ab;
    q31_t d = dq.d;
    q31_t q = dq.q;
    q31_t s = sin_th;
    q31_t c = cos_th;
    ab.alpha = sat_q15((d * c - q * s + 16384) >> 15);
    ab.beta  = sat_q15((d * s + q * c + 16384) >> 15);
    return ab;
}

q15_t pi_update_q15(PiLoopQ15& pi, q15_t ref, q15_t meas) {
    q31_t err = static_cast<q31_t>(ref) - static_cast<q31_t>(meas);

    // P term in Q15: (kp_q12 * err) >> 12
    q31_t p_term = (pi.kp_q12 * err) >> 12;

    // Candidate integral update (Q30 -> Q15 via >> 15)
    q31_t new_int = pi.integral + err * pi.ki_dt_q15;
    q31_t i_max_q30 = static_cast<q31_t>(pi.out_max) << 15;
    q31_t i_min_q30 = static_cast<q31_t>(pi.out_min) << 15;
    if (new_int > i_max_q30) new_int = i_max_q30;
    if (new_int < i_min_q30) new_int = i_min_q30;

    q31_t i_term = new_int >> 15;
    q31_t raw_out = p_term + i_term;

    // Conditional integration anti-windup: freeze integrator if saturated in same direction
    bool sat_hi = (raw_out > pi.out_max) && (err > 0);
    bool sat_lo = (raw_out < pi.out_min) && (err < 0);
    if (!sat_hi && !sat_lo) {
        pi.integral = new_int;
    }

    if (raw_out > pi.out_max) return pi.out_max;
    if (raw_out < pi.out_min) return pi.out_min;
    return static_cast<q15_t>(raw_out);
}

DqQ15 limit_voltage_circle(DqQ15 v, q15_t v_max) {
    q31_t vd = v.d;
    q31_t vq = v.q;
    uint32_t mag2 = static_cast<uint32_t>(vd * vd + vq * vq);
    uint32_t vmax2 = static_cast<uint32_t>(v_max) * static_cast<uint32_t>(v_max);
    if (mag2 <= vmax2 || mag2 == 0u) return v;

    uint32_t mag = isqrt32(mag2);
    if (mag == 0u) return v;

    DqQ15 out;
    out.d = sat_q15((vd * static_cast<q31_t>(v_max)) / static_cast<q31_t>(mag));
    out.q = sat_q15((vq * static_cast<q31_t>(v_max)) / static_cast<q31_t>(mag));
    return out;
}

PwmDutiesQ15 svpwm_modulate_q15(AlphaBetaQ15 v_ab) {
    // 1. Identify SVPWM sector 1..6 using modified inverse Clarke signs
    // u1 = v_beta
    // u2 = (sqrt(3)/2)*v_alpha - 0.5*v_beta
    // u3 = -(sqrt(3)/2)*v_alpha - 0.5*v_beta
    q31_t va = v_ab.alpha;
    q31_t vb = v_ab.beta;
    q31_t sqrt3_va = (static_cast<q31_t>(Q15_SQRT3_DIV2) * va + 16384) >> 15;
    q31_t half_vb  = vb >> 1;

    q31_t u1 = vb;
    q31_t u2 = sqrt3_va - half_vb;
    q31_t u3 = -sqrt3_va - half_vb;

    uint8_t sector_bits = 0;
    if (u1 > 0) sector_bits |= 1u;
    if (u2 > 0) sector_bits |= 2u;
    if (u3 > 0) sector_bits |= 4u;

    // Standard lookup from (A,B,C) bits to physical hexagon sector 1..6
    static constexpr uint8_t sector_lut[8] = { 1, 2, 6, 1, 4, 3, 5, 1 };
    uint8_t sector = sector_lut[sector_bits & 7u];

    // 2. Inverse Clarke phase references (line-to-neutral in [-1/sqrt(3), +1/sqrt(3)])
    q31_t ph_a = va;
    q31_t ph_b = -(va >> 1) + sqrt3_va;
    q31_t ph_c = -(va >> 1) - sqrt3_va;

    // 3. Min-max zero-sequence saddle injection (identical to centered 7-segment SVPWM)
    q31_t vmin = ph_a;
    if (ph_b < vmin) vmin = ph_b;
    if (ph_c < vmin) vmin = ph_c;

    q31_t vmax = ph_a;
    if (ph_b > vmax) vmax = ph_b;
    if (ph_c > vmax) vmax = ph_c;

    q31_t v_zero = -((vmin + vmax) >> 1);

    // Map [-0.5, +0.5] modulated phase voltage around Vdc/2 into [0, 32767] duty
    auto clamp_duty = [](q31_t d) -> q15_t {
        if (d < 0) return 0;
        if (d > Q15_MAX) return Q15_MAX;
        return static_cast<q15_t>(d);
    };

    PwmDutiesQ15 out;
    out.da = clamp_duty(Q15_HALF + ph_a + v_zero);
    out.db = clamp_duty(Q15_HALF + ph_b + v_zero);
    out.dc = clamp_duty(Q15_HALF + ph_c + v_zero);
    out.sector = sector;
    return out;
}

PwmDutiesQ15 foc_step(
    FocController& ctrl,
    q15_t ia_q15,
    q15_t ib_q15,
    uint16_t elec_angle_u16,
    q15_t id_ref,
    q15_t iq_ref
) {
    q15_t sin_th = 0;
    q15_t cos_th = 0;
    sin_cos_q15(ctrl.trig, elec_angle_u16, sin_th, cos_th);

    AlphaBetaQ15 i_ab = clarke_q15(ia_q15, ib_q15);
    DqQ15 i_dq = park_q15(i_ab, sin_th, cos_th);
    ctrl.id_meas = i_dq.d;
    ctrl.iq_meas = i_dq.q;

    DqQ15 v_dq;
    v_dq.d = pi_update_q15(ctrl.pi_d, id_ref, i_dq.d);
    v_dq.q = pi_update_q15(ctrl.pi_q, iq_ref, i_dq.q);
    v_dq = limit_voltage_circle(v_dq, Q15_V_CIRCLE_MAX);

    ctrl.vd_cmd = v_dq.d;
    ctrl.vq_cmd = v_dq.q;
    ctrl.iq_ref = iq_ref;

    AlphaBetaQ15 v_ab = inv_park_q15(v_dq, sin_th, cos_th);
    return svpwm_modulate_q15(v_ab);
}

} // namespace foc
