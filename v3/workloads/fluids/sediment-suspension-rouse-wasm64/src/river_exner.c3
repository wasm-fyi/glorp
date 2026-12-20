module river_exner;

import math_util;
import rouse;

const usz NX = 44;
const usz NY = 22;
const usz NCELLS = NX * NY;

struct RiverModel {
    double dx;
    double dy;
    double d50;
    double ws;
    double q_inlet;       // unit discharge m^2/s
    double manning_n;
    double[NCELLS] zb;    // bed elevation (m)
    double[NCELLS] zb_next;
    double[NCELLS] eta;   // water surface elevation (m)
    double[NCELLS] depth; // local water depth h (m)
    double[NCELLS] u;     // x-velocity (m/s)
    double[NCELLS] v;     // y-velocity (m/s)
    double[NCELLS] conc;  // depth-averaged suspended sediment concentration (m^3/m^3)
    double[NCELLS] conc_next;
    double[NCELLS] ro_num;// local Rouse number
    double[NCELLS] qbx;   // bedload flux x (m^2/s)
    double[NCELLS] qby;   // bedload flux y (m^2/s)
    double[NCELLS] shear_amp; // horseshoe-vortex / curvature shear amplification factor
    bool[NCELLS] solid;   // bridge pier mask
}

fn usz idx(usz ix, usz iy) @inline {
    return iy * NX + ix;
}

fn void init_channel(RiverModel* m, bool with_piers, double meander_amp) {
    m.dx = 1.5;
    m.dy = 1.5;
    m.d50 = 0.00028;
    m.ws = rouse::settling_velocity(m.d50);
    m.q_inlet = 3.6;
    m.manning_n = 0.026;

    double slope_x = 0.00075;
    double pier1_x = 16.0 * m.dx;
    double pier1_y = 7.5 * m.dy;
    double pier2_x = 27.0 * m.dx;
    double pier2_y = 14.5 * m.dy;
    double pier_r = 2.1 * m.dx;

    for (usz iy = 0; iy < NY; iy++) {
        for (usz ix = 0; ix < NX; ix++) {
            usz id = idx(ix, iy);
            double x = ((double)ix + 0.5) * m.dx;
            double y = ((double)iy + 0.5) * m.dy;
            double y_center = 0.5 * (double)NY * m.dy + meander_amp * math_util::sin_d(2.0 * math_util::PI * x / ((double)NX * m.dx));
            double dy_c = (y - y_center) / (0.5 * (double)NY * m.dy);

            // Parabolic cross-section + longitudinal slope + gentle alternating bar perturbation
            double bar = 0.08 * math_util::sin_d(2.0 * math_util::PI * x / (18.0 * m.dx)) * dy_c;
            double base_zb = 2.5 - slope_x * x + 0.45 * dy_c * dy_c + bar;
            double base_eta = 5.4 - slope_x * x;

            m.zb[id] = base_zb;
            m.zb_next[id] = base_zb;
            m.eta[id] = base_eta;
            m.depth[id] = math_util::fmax_d(base_eta - base_zb, 0.25);
            m.conc[id] = 0.0004;
            m.conc_next[id] = 0.0004;
            m.ro_num[id] = 1.0;
            m.qbx[id] = 0.0;
            m.qby[id] = 0.0;
            m.solid[id] = false;
            m.shear_amp[id] = 1.0;

            if (with_piers) {
                double d1 = math_util::sqrt_d((x - pier1_x) * (x - pier1_x) + (y - pier1_y) * (y - pier1_y));
                double d2 = math_util::sqrt_d((x - pier2_x) * (x - pier2_x) + (y - pier2_y) * (y - pier2_y));
                if (d1 < pier_r || d2 < pier_r) {
                    m.solid[id] = true;
                    m.conc[id] = 0.0;
                } else {
                    // Horseshoe vortex & streamline contraction amplification near pier nose/sides
                    double r1 = d1 / pier_r;
                    double r2 = d2 / pier_r;
                    double amp1 = (r1 < 2.6) ? (1.0 + 1.15 * math_util::exp_d(-1.4 * (r1 - 1.0))) : 1.0;
                    double amp2 = (r2 < 2.6) ? (1.0 + 1.15 * math_util::exp_d(-1.4 * (r2 - 1.0))) : 1.0;
                    m.shear_amp[id] = math_util::fmax_d(amp1, amp2);
                }
            }
        }
    }
}

fn void update_hydrodynamics(RiverModel* m, double flood_mult, double meander_amp) {
    double q_eff = m.q_inlet * flood_mult;
    double len_x = (double)NX * m.dx;
    double half_w = 0.5 * (double)NY * m.dy;

    for (usz iy = 0; iy < NY; iy++) {
        for (usz ix = 0; ix < NX; ix++) {
            usz id = idx(ix, iy);
            if (m.solid[id]) {
                m.u[id] = 0.0;
                m.v[id] = 0.0;
                m.depth[id] = 0.25;
                continue;
            }
            double x = ((double)ix + 0.5) * m.dx;
            double h = math_util::clamp_d(m.eta[id] - m.zb[id], 0.25, 8.0);
            m.depth[id] = h;

            // Main streamwise velocity inversely scaled by depth with pier deflection
            double umag = math_util::clamp_d(q_eff / h, 0.2, 4.5);
            double dyc_dx = meander_amp * (2.0 * math_util::PI / len_x) * math_util::sin_d(2.0 * math_util::PI * x / len_x + 0.5 * math_util::PI);

            // Deflect flow around solid neighbors
            double steer = dyc_dx;
            if (ix + 1 < NX && m.solid[idx(ix + 1, iy)]) {
                double y_mid = (double)iy;
                steer += (y_mid < (double)NY * 0.5) ? -0.45 : 0.45;
            }
            if (iy > 0 && m.solid[idx(ix, iy - 1)]) steer += 0.25;
            if (iy + 1 < NY && m.solid[idx(ix, iy + 1)]) steer -= 0.25;

            // Wall damping at banks
            double y_norm = (((double)iy + 0.5) * m.dy - half_w) / half_w;
            double bank_prof = math_util::fmax_d(1.0 - 0.35 * y_norm * y_norm, 0.4);
            m.u[id] = umag * bank_prof;
            m.v[id] = umag * bank_prof * math_util::clamp_d(steer, -0.7, 0.7);
        }
    }
}

fn void step_sediment_and_exner(RiverModel* m, double dt) {
    double disp = 0.18; // horizontal turbulent eddy diffusivity (m^2/s)
    double[NCELLS] erosion_minus_dep;

    for (usz iy = 0; iy < NY; iy++) {
        for (usz ix = 0; ix < NX; ix++) {
            usz id = idx(ix, iy);
            if (m.solid[id]) {
                m.conc_next[id] = 0.0;
                m.qbx[id] = 0.0;
                m.qby[id] = 0.0;
                erosion_minus_dep[id] = 0.0;
                continue;
            }

            double h = m.depth[id];
            double u = m.u[id];
            double v = m.v[id];
            double speed = math_util::sqrt_d(u * u + v * v);
            double cf = rouse::G_ACCEL * (m.manning_n * m.manning_n) / math_util::pow_d(h, 1.0 / 3.0);
            double tau_b = rouse::RHO_W * cf * speed * speed * m.shear_amp[id];
            double u_star = math_util::sqrt_d(tau_b / rouse::RHO_W);
            double shields = tau_b / ((rouse::RHO_S - rouse::RHO_W) * rouse::G_ACCEL * m.d50);

            double ro = 1.0;
            double c_eq = rouse::equilibrium_concentration(u_star, h, m.d50, m.ws, &ro);
            m.ro_num[id] = ro;

            // Upwind advection of suspended sediment concentration
            usz ix_w = (ix > 0 && !m.solid[idx(ix - 1, iy)]) ? ix - 1 : ix;
            usz ix_e = (ix + 1 < NX && !m.solid[idx(ix + 1, iy)]) ? ix + 1 : ix;
            usz iy_s = (iy > 0 && !m.solid[idx(ix, iy - 1)]) ? iy - 1 : iy;
            usz iy_n = (iy + 1 < NY && !m.solid[idx(ix, iy + 1)]) ? iy + 1 : iy;

            double c_c = m.conc[id];
            double c_w = (ix == 0) ? 0.00045 : m.conc[idx(ix_w, iy)];
            double c_e = m.conc[idx(ix_e, iy)];
            double c_s = m.conc[idx(ix, iy_s)];
            double c_n = m.conc[idx(ix, iy_n)];

            double adv_x = (u >= 0.0) ? u * (c_c - c_w) / m.dx : u * (c_e - c_c) / m.dx;
            double adv_y = (v >= 0.0) ? v * (c_c - c_s) / m.dy : v * (c_n - c_c) / m.dy;
            double lap_c = (c_e - 2.0 * c_c + c_w) / (m.dx * m.dx) + (c_n - 2.0 * c_c + c_s) / (m.dy * m.dy);

            // Semi-implicit settling/erosion exchange: dC/dt = ... + (ws/h)*(C_eq - C)
            double rate = m.ws / h;
            double c_adv = c_c + dt * (-adv_x - adv_y + disp * lap_c);
            double c_new = (c_adv + dt * rate * c_eq) / (1.0 + dt * rate);
            c_new = math_util::clamp_d(c_new, 0.0, 0.08);
            m.conc_next[id] = c_new;

            // Net vertical flux E - D = ws * (C_eq - C_new)
            erosion_minus_dep[id] = m.ws * (c_eq - c_new);

            // Bedload vector with transverse bed-slope gravity correction (Ikeda)
            double qb_mag = rouse::mpm_bedload_mag(shields, m.d50);
            double inv_spd = (speed > 1e-6) ? (1.0 / speed) : 0.0;
            double dz_dx = (m.zb[idx(ix_e, iy)] - m.zb[idx(ix_w, iy)]) / (2.0 * m.dx);
            double dz_dy = (m.zb[idx(ix, iy_n)] - m.zb[idx(ix, iy_s)]) / (2.0 * m.dy);
            double slope_fac = 1.6 / math_util::sqrt_d(math_util::fmax_d(shields, 0.05));
            double dir_x = u * inv_spd - slope_fac * dz_dx;
            double dir_y = v * inv_spd - slope_fac * dz_dy;
            m.qbx[id] = qb_mag * dir_x;
            m.qby[id] = qb_mag * dir_y;
        }
    }

    for (usz i = 0; i < NCELLS; i++) {
        m.conc[i] = m.conc_next[i];
    }

    // Coupled Exner bed-elevation update: (1 - p) * dzb/dt = -div(qb) + (D - E)
    double inv_one_minus_p = 1.0 / (1.0 - rouse::POROSITY);
    for (usz iy = 0; iy < NY; iy++) {
        for (usz ix = 0; ix < NX; ix++) {
            usz id = idx(ix, iy);
            if (m.solid[id]) {
                m.zb_next[id] = m.zb[id];
                continue;
            }
            if (ix == 0 || ix == NX - 1 || iy == 0 || iy == NY - 1) {
                m.zb_next[id] = m.zb[id];
                continue;
            }
            double qx_e = m.solid[idx(ix + 1, iy)] ? m.qbx[id] : m.qbx[idx(ix + 1, iy)];
            double qx_w = m.solid[idx(ix - 1, iy)] ? m.qbx[id] : m.qbx[idx(ix - 1, iy)];
            double qy_n = m.solid[idx(ix, iy + 1)] ? m.qby[id] : m.qby[idx(ix, iy + 1)];
            double qy_s = m.solid[idx(ix, iy - 1)] ? m.qby[id] : m.qby[idx(ix, iy - 1)];

            double div_qb = (qx_e - qx_w) / (2.0 * m.dx) + (qy_n - qy_s) / (2.0 * m.dy);
            double dzb = dt * inv_one_minus_p * (-div_qb - erosion_minus_dep[id]);
            m.zb_next[id] = math_util::clamp_d(m.zb[id] + dzb, 0.2, 4.8);
        }
    }

    // Angle-of-repose local slope relaxation inside scour pits
    double max_dz = 0.58 * m.dx; // ~30 deg underwater repose angle
    for (usz iy = 1; iy < NY - 1; iy++) {
        for (usz ix = 1; ix < NX - 1; ix++) {
            usz id = idx(ix, iy);
            if (m.solid[id]) continue;
            double zc = m.zb_next[id];
            double avg = 0.0;
            int cnt = 0;
            usz[4] nb = { idx(ix - 1, iy), idx(ix + 1, iy), idx(ix, iy - 1), idx(ix, iy + 1) };
            bool steep = false;
            for (int k = 0; k < 4; k++) {
                if (m.solid[nb[k]]) continue;
                double diff = math_util::fabs(zc - m.zb_next[nb[k]]);
                if (diff > max_dz) steep = true;
                avg += m.zb_next[nb[k]];
                cnt++;
            }
            if (steep && cnt > 0) {
                m.zb[id] = 0.75 * zc + 0.25 * (avg / (double)cnt);
            } else {
                m.zb[id] = zc;
            }
        }
    }
}
