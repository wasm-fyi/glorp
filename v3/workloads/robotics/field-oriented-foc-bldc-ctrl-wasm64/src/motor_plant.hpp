#pragma once

#include "foc.hpp"

namespace foc {

// Continuous-time surface-mount PMSM / BLDC plant integrated in dq frame
// driven by 3-phase inverter SVPWM duty cycles.
struct BldcMotorPlant {
    double v_dc;       // DC bus voltage (V)
    double i_scale;    // Q15 current full-scale (A)
    double r_s;        // Phase resistance (Ohm)
    double l_s;        // Phase inductance (H)
    double lambda_pm;  // Permanent magnet flux linkage (Wb)
    double pole_pairs; // Pole pairs p
    double j_inertia;  // Rotor + load inertia (kg*m^2)
    double b_damp;     // Viscous damping (N*m*s/rad)

    double id;         // A
    double iq;         // A
    double omega_m;    // Mechanical rad/s
    double theta_e;    // Electrical angle (rad)
};

inline void motor_init(BldcMotorPlant& m, double v_dc, double i_scale, double pole_pairs) {
    m.v_dc = v_dc;
    m.i_scale = i_scale;
    m.r_s = 0.28;
    m.l_s = 0.00045;
    m.lambda_pm = 0.018;
    m.pole_pairs = pole_pairs;
    m.j_inertia = 0.00032;
    m.b_damp = 0.0004;
    m.id = 0.0;
    m.iq = 0.0;
    m.omega_m = 0.0;
    m.theta_e = 0.0;
}

inline uint16_t motor_elec_angle_u16(const BldcMotorPlant& m) {
    constexpr double two_pi = 6.28318530717958647692;
    double wrapped = fmod(m.theta_e, two_pi);
    if (wrapped < 0.0) wrapped += two_pi;
    double scaled = wrapped * (65536.0 / two_pi);
    return static_cast<uint16_t>(static_cast<uint32_t>(scaled) & 0xFFFFu);
}

inline void motor_sample_currents_q15(const BldcMotorPlant& m, q15_t& ia_out, q15_t& ib_out) {
    double c = cos(m.theta_e);
    double s = sin(m.theta_e);
    double i_alpha = m.id * c - m.iq * s;
    double i_beta  = m.id * s + m.iq * c;

    double ia = i_alpha;
    double ib = -0.5 * i_alpha + 0.8660254037844386 * i_beta;
    ia_out = float_to_q15(ia / m.i_scale);
    ib_out = float_to_q15(ib / m.i_scale);
}

inline void motor_step_plant(BldcMotorPlant& m, PwmDutiesQ15 pwm, double load_torque, double dt) {
    // Reconstruct average leg voltages relative to DC midpoint
    double va = (q15_to_float(pwm.da) - 0.5) * m.v_dc;
    double vb = (q15_to_float(pwm.db) - 0.5) * m.v_dc;
    double vc = (q15_to_float(pwm.dc) - 0.5) * m.v_dc;
    double v_cm = (va + vb + vc) / 3.0;
    va -= v_cm;
    vb -= v_cm;
    vc -= v_cm;

    // Clarke -> Park into rotor dq frame
    double v_alpha = va;
    double v_beta = (va + 2.0 * vb) * 0.5773502691896258;
    double c = cos(m.theta_e);
    double s = sin(m.theta_e);
    double vd = v_alpha * c + v_beta * s;
    double vq = -v_alpha * s + v_beta * c;

    // Sub-step electrical ODE for stiff L/R stability at 20 kHz
    constexpr int substeps = 4;
    double sub_dt = dt / static_cast<double>(substeps);
    for (int k = 0; k < substeps; ++k) {
        double omega_e = m.pole_pairs * m.omega_m;
        double did = (vd - m.r_s * m.id + omega_e * m.l_s * m.iq) / m.l_s;
        double diq = (vq - m.r_s * m.iq - omega_e * (m.l_s * m.id + m.lambda_pm)) / m.l_s;
        m.id += did * sub_dt;
        m.iq += diq * sub_dt;

        double t_elec = 1.5 * m.pole_pairs * m.lambda_pm * m.iq;
        double domega = (t_elec - m.b_damp * m.omega_m - load_torque) / m.j_inertia;
        m.omega_m += domega * sub_dt;
        m.theta_e += (m.pole_pairs * m.omega_m) * sub_dt;
    }
}

} // namespace foc
