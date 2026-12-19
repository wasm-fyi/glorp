module dde;

import math_pure;
import history;

const int MODEL_MACKEY_GLASS = 0;
const int MODEL_HUTCHINSON   = 1;
const int MODEL_GOODWIN      = 2;

struct DdeConfig {
    int model_id;
    int dim;
    double t0;
    double t_end;
    double tau1;
    double tau2;
    double rtol;
    double atol;
    double h_init;
    double h_max;
}

struct DdeStats {
    int steps_accepted;
    int steps_rejected;
    int breaks_hit;
    math_pure::Double4 y_final;
    double checksum_acc;
}

fn math_pure::Double4 initial_history(int model_id, double t) {
    if (model_id == MODEL_MACKEY_GLASS) {
        double v = 0.9 + 0.12 * math_pure::sin_f64(1.5 * t);
        return { v, 0.0, 0.0, 0.0 };
    } else if (model_id == MODEL_HUTCHINSON) {
        double v = 0.45 + 0.05 * math_pure::cos_f64(t);
        return { v, 0.0, 0.0, 0.0 };
    } else {
        return { 0.8, 0.5, 0.6, 0.0 };
    }
}

fn math_pure::Double4 eval_delay_state(history::HistoryRing* ring, DdeConfig* cfg, double t_del) {
    if (t_del <= cfg.t0) {
        return initial_history(cfg.model_id, t_del);
    }
    return history::ring_eval(ring, t_del);
}

fn math_pure::Double4 eval_rhs(history::HistoryRing* ring, DdeConfig* cfg, double t, math_pure::Double4 y) {
    if (cfg.model_id == MODEL_MACKEY_GLASS) {
        math_pure::Double4 ydel = eval_delay_state(ring, cfg, t - cfg.tau1);
        double yd = ydel[0] > 0.0 ? ydel[0] : 0.0;
        double prod = 2.0 * yd / (1.0 + math_pure::pow_pos(yd, 9.65));
        return { prod - 1.0 * y[0], 0.0, 0.0, 0.0 };
    } else if (cfg.model_id == MODEL_HUTCHINSON) {
        math_pure::Double4 ydel = eval_delay_state(ring, cfg, t - cfg.tau1);
        double dy = 1.8 * y[0] * (1.0 - ydel[0]);
        return { dy, 0.0, 0.0, 0.0 };
    } else {
        math_pure::Double4 yd1 = eval_delay_state(ring, cfg, t - cfg.tau1);
        math_pure::Double4 yd2 = eval_delay_state(ring, cfg, t - cfg.tau2);
        double z = yd1[2] > 0.0 ? yd1[2] : 0.0;
        double z4 = z * z * z * z;
        double dy0 = 1.8 / (1.0 + z4) - 0.55 * y[0];
        double dy1 = 0.9 * yd2[0] - 0.60 * y[1];
        double dy2 = 0.85 * y[1] - 0.50 * y[2];
        return { dy0, dy1, dy2, 0.0 };
    }
}

// Bogacki-Shampine RK23 adaptive DDE solver with FSAL and discontinuity step-clamping
fn DdeStats solve_dde(history::HistoryRing* ring, DdeConfig* cfg) {
    DdeStats stats;
    stats.steps_accepted = 0;
    stats.steps_rejected = 0;
    stats.breaks_hit = 0;
    stats.checksum_acc = 0.0;

    double t = cfg.t0;
    math_pure::Double4 y = initial_history(cfg.model_id, t);
    math_pure::Double4 k1 = eval_rhs(ring, cfg, t, y);
    history::ring_init(ring, t, y, k1);
    history::build_discontinuities(ring, cfg.t0, cfg.t_end, cfg.tau1, cfg.tau2);

    double h = cfg.h_init;
    double err_prev = 1.0;
    int max_iters = 20000;

    for (int iter = 0; iter < max_iters && t < cfg.t_end - 1e-12; iter++) {
        // Advance break pointer past current t
        while (ring.next_break_idx < ring.num_breaks && ring.breaks[ring.next_break_idx] <= t + 1e-12) {
            ring.next_break_idx++;
        }

        double h_step = h;
        bool hit_break = false;
        if (ring.next_break_idx < ring.num_breaks) {
            double tb = ring.breaks[ring.next_break_idx];
            if (t + h_step >= tb - 1e-12) {
                h_step = tb - t;
                hit_break = true;
            }
        }
        if (t + h_step >= cfg.t_end - 1e-12) {
            h_step = cfg.t_end - t;
            hit_break = false;
        }
        if (h_step < 1e-9) h_step = 1e-9;

        // Bogacki-Shampine 4-stage FSAL RK23
        math_pure::Double4 y2 = y + (0.5 * h_step) * k1;
        math_pure::Double4 k2 = eval_rhs(ring, cfg, t + 0.5 * h_step, y2);

        math_pure::Double4 y3 = y + (0.75 * h_step) * k2;
        math_pure::Double4 k3 = eval_rhs(ring, cfg, t + 0.75 * h_step, y3);

        math_pure::Double4 y_next = y + h_step * ((2.0 / 9.0) * k1 + (1.0 / 3.0) * k2 + (4.0 / 9.0) * k3);
        double t_next = t + h_step;
        math_pure::Double4 k4 = eval_rhs(ring, cfg, t_next, y_next);

        // Embedded 2nd-order error vector: e = h * ((-5/72)*k1 + (1/12)*k2 + (1/9)*k3 - (1/8)*k4)
        math_pure::Double4 err_vec = h_step * (
            (-5.0 / 72.0) * k1 + (1.0 / 12.0) * k2 + (1.0 / 9.0) * k3 - (1.0 / 8.0) * k4
        );

        // Scaled RMS error norm across active state components
        double err_sq = 0.0;
        for (int d = 0; d < cfg.dim; d++) {
            double sc = cfg.atol + cfg.rtol * math_pure::max_f64(math_pure::abs_f64(y[d]), math_pure::abs_f64(y_next[d]));
            double ratio = err_vec[d] / sc;
            err_sq += ratio * ratio;
        }
        double err_norm = math_pure::sqrt_f64(err_sq / (double)cfg.dim);
        if (err_norm < 1e-16) err_norm = 1e-16;

        if (err_norm <= 1.0 || h_step <= 1e-7) {
            t = t_next;
            y = y_next;
            k1 = k4; // FSAL reuse!
            history::ring_push(ring, t, y, k1);
            stats.steps_accepted++;
            if (hit_break) stats.breaks_hit++;

            // Accumulate trajectory diagnostics every accepted step
            stats.checksum_acc += y[0] * 0.01 + (double)cfg.dim * y[1] * 0.01;

            // PI step-size controller (order p=3, exponent 1/3)
            if (!hit_break) {
                double fac = 0.9 * math_pure::pow_pos(1.0 / err_norm, 0.25) * math_pure::pow_pos(err_prev, 0.08);
                fac = math_pure::min_f64(2.5, math_pure::max_f64(0.2, fac));
                h = math_pure::min_f64(cfg.h_max, h_step * fac);
                err_prev = math_pure::max_f64(err_norm, 1e-4);
            }
        } else {
            stats.steps_rejected++;
            double fac = 0.9 * math_pure::pow_pos(1.0 / err_norm, 1.0 / 3.0);
            fac = math_pure::max_f64(0.1, math_pure::min_f64(0.5, fac));
            h = h_step * fac;
        }
    }

    stats.y_final = y;
    return stats;
}
