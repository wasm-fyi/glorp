#pragma once

#include "q15_math.hpp"

namespace foc {

struct AlphaBetaQ15 {
    q15_t alpha;
    q15_t beta;
};

struct DqQ15 {
    q15_t d;
    q15_t q;
};

struct PwmDutiesQ15 {
    q15_t da;     // [0, 32767] representing [0, 100%)
    q15_t db;
    q15_t dc;
    uint8_t sector; // 1..6 SVPWM hexagon sector
};

struct PiLoopQ15 {
    q31_t kp_q12;      // proportional gain in Q12 (4096 = 1.0)
    q31_t ki_dt_q15;   // integral gain * dt in Q15
    q31_t integral;    // Q30 accumulator
    q15_t out_min;
    q15_t out_max;
};

struct FocController {
    TrigLut trig;
    PiLoopQ15 pi_d;
    PiLoopQ15 pi_q;
    PiLoopQ15 pi_vel;
    q15_t id_meas;
    q15_t iq_meas;
    q15_t vd_cmd;
    q15_t vq_cmd;
    q15_t iq_ref;
};

void foc_init(FocController& ctrl);

// Amplitude-invariant Clarke transform (ia + ib + ic = 0)
AlphaBetaQ15 clarke_q15(q15_t ia, q15_t ib);

// Park transform: alpha-beta -> d-q rotating frame
DqQ15 park_q15(AlphaBetaQ15 ab, q15_t sin_th, q15_t cos_th);

// Inverse Park transform: d-q -> alpha-beta stationary frame
AlphaBetaQ15 inv_park_q15(DqQ15 dq, q15_t sin_th, q15_t cos_th);

// PI loop update with clamping and anti-windup back-calculation
q15_t pi_update_q15(PiLoopQ15& pi, q15_t ref, q15_t meas);

// Circular magnitude limiter ensuring |v| <= Q15_V_CIRCLE_MAX (1/sqrt(3))
DqQ15 limit_voltage_circle(DqQ15 v, q15_t v_max);

// 7-segment SVPWM modulation via sector identification and saddle-wave zero-sequence injection
PwmDutiesQ15 svpwm_modulate_q15(AlphaBetaQ15 v_ab);

// Full single FOC tick: Clarke -> Park -> d/q PI -> circle limit -> InvPark -> SVPWM
PwmDutiesQ15 foc_step(
    FocController& ctrl,
    q15_t ia_q15,
    q15_t ib_q15,
    uint16_t elec_angle_u16,
    q15_t id_ref,
    q15_t iq_ref
);

} // namespace foc
