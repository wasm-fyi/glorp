#include "glorp_shim.h"
#include "xxhash.h"
#include "foc.hpp"
#include "motor_plant.hpp"

namespace {

bool verify_foc_invariants(const foc::TrigLut& lut) {
    // 1. Clarke + Inverse Clarke on balanced 3-phase current
    foc::q15_t ia = 16000;
    foc::q15_t ib = -9500;
    foc::AlphaBetaQ15 ab = foc::clarke_q15(ia, ib);
    foc::q31_t recon_ib = (-(static_cast<foc::q31_t>(ab.alpha) >> 1) +
        ((static_cast<foc::q31_t>(foc::Q15_SQRT3_DIV2) * ab.beta + 16384) >> 15));
    if (recon_ib - ib > 4 || ib - recon_ib > 4) return false;

    // 2. Park + Inverse Park round-trip across 64 angles
    for (uint32_t k = 0; k < 64; ++k) {
        uint16_t ang = static_cast<uint16_t>(k * 1024u);
        foc::q15_t s = 0, c = 0;
        foc::sin_cos_q15(lut, ang, s, c);

        foc::AlphaBetaQ15 orig{ 14200, -11300 };
        foc::DqQ15 dq = foc::park_q15(orig, s, c);
        foc::AlphaBetaQ15 back = foc::inv_park_q15(dq, s, c);

        int32_t da = back.alpha - orig.alpha;
        int32_t db = back.beta - orig.beta;
        if (da < -5 || da > 5 || db < -5 || db > 5) return false;
    }

    // 3. SVPWM linear circle boundary & 6-sector coverage check
    uint8_t seen_sectors = 0;
    for (uint32_t k = 0; k < 24; ++k) {
        uint16_t ang = static_cast<uint16_t>((k * 65536u) / 24u);
        foc::q15_t s = 0, c = 0;
        foc::sin_cos_q15(lut, ang, s, c);
        foc::AlphaBetaQ15 v_ab{
            foc::mul_q15(foc::Q15_V_CIRCLE_MAX, c),
            foc::mul_q15(foc::Q15_V_CIRCLE_MAX, s)
        };
        foc::PwmDutiesQ15 pwm = foc::svpwm_modulate_q15(v_ab);
        if (pwm.da < 0 || pwm.db < 0 || pwm.dc < 0) return false;
        if (pwm.sector < 1 || pwm.sector > 6) return false;
        seen_sectors |= static_cast<uint8_t>(1u << (pwm.sector - 1u));
    }
    if (seen_sectors != 0x3Fu) return false;

    return true;
}

struct TelemetrySample {
    int16_t id;
    int16_t iq;
    int16_t vd;
    int16_t vq;
    int16_t da;
    int16_t db;
    int16_t dc;
    uint16_t theta_e;
    int32_t omega_m_q16;
};

} // namespace

extern "C" uint64_t benchmark(void) {
    glorp_heap_reset();

    foc::FocController ctrl;
    foc::foc_init(ctrl);

    if (!verify_foc_invariants(ctrl.trig)) {
        return 0xDEAD0001ULL;
    }

    constexpr uint32_t STEPS_EP1 = 3000;
    constexpr uint32_t STEPS_EP2 = 3000;
    constexpr uint32_t TOTAL_STEPS = STEPS_EP1 + STEPS_EP2;
    auto* log_buf = static_cast<TelemetrySample*>(
        glorp_malloc(TOTAL_STEPS * sizeof(TelemetrySample))
    );
    if (!log_buf) return 0xDEAD0002ULL;

    foc::BldcMotorPlant motor;
    constexpr double DT = 0.00005; // 20 kHz FOC rate

    // Episode 1: Gimbal velocity control with step reference + external load disturbance
    foc::motor_init(motor, 24.0, 12.0, 7.0);
    for (uint32_t k = 0; k < STEPS_EP1; ++k) {
        double omega_ref = (k < 1500) ? 45.0 : 95.0; // rad/s mechanical
        double load_t = (k >= 2000 && k < 2600) ? 0.22 : 0.02;

        foc::q15_t w_ref_q15 = foc::float_to_q15(omega_ref / 160.0);
        foc::q15_t w_meas_q15 = foc::float_to_q15(motor.omega_m / 160.0);
        foc::q15_t iq_ref = foc::pi_update_q15(ctrl.pi_vel, w_ref_q15, w_meas_q15);

        foc::q15_t ia = 0, ib = 0;
        foc::motor_sample_currents_q15(motor, ia, ib);
        uint16_t th_u16 = foc::motor_elec_angle_u16(motor);

        foc::PwmDutiesQ15 pwm = foc::foc_step(ctrl, ia, ib, th_u16, 0, iq_ref);
        foc::motor_step_plant(motor, pwm, load_t, DT);

        log_buf[k] = TelemetrySample{
            ctrl.id_meas, ctrl.iq_meas, ctrl.vd_cmd, ctrl.vq_cmd,
            pwm.da, pwm.db, pwm.dc, th_u16,
            static_cast<int32_t>(motor.omega_m * 65536.0)
        };
    }

    // Episode 2: Quadruped actuator rapid torque reversal under heavy load
    foc::foc_init(ctrl);
    foc::motor_init(motor, 48.0, 28.0, 10.0);
    for (uint32_t k = 0; k < STEPS_EP2; ++k) {
        foc::q15_t iq_ref = 18000;
        if (k >= 1000 && k < 2000) iq_ref = -18000;
        else if (k >= 2000) iq_ref = 9500;

        double load_t = 0.35 * sin(static_cast<double>(k) * 0.015);

        foc::q15_t ia = 0, ib = 0;
        foc::motor_sample_currents_q15(motor, ia, ib);
        uint16_t th_u16 = foc::motor_elec_angle_u16(motor);

        foc::PwmDutiesQ15 pwm = foc::foc_step(ctrl, ia, ib, th_u16, 0, iq_ref);
        foc::motor_step_plant(motor, pwm, load_t, DT);

        log_buf[STEPS_EP1 + k] = TelemetrySample{
            ctrl.id_meas, ctrl.iq_meas, ctrl.vd_cmd, ctrl.vq_cmd,
            pwm.da, pwm.db, pwm.dc, th_u16,
            static_cast<int32_t>(motor.omega_m * 65536.0)
        };
    }

    return XXH64(log_buf, TOTAL_STEPS * sizeof(TelemetrySample), 0x464F435F513135ULL);
}
