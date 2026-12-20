module bootstrap;

import daycount;
import qmath;
import spline;

extern(C) @nogc nothrow:

enum InstrumentKind : ubyte {
    DEPOSIT = 0,
    FRA = 1,
    OIS_SWAP = 2,
}

struct CurveInstrument {
    InstrumentKind kind;
    int start_serial;
    int end_serial;
    int months_tenor; // for OIS swap schedule generation
    double quote_rate; // annualized decimal rate (e.g., 0.0435)
    DayCount dc;
}

struct BootstrappedCurve {
    int val_serial;
    size_t num_pillars; // excludes t=0 knot (total spline knots = num_pillars + 1)
    double[MAX_PILLARS] pillar_times;
    double[MAX_PILLARS] pillar_log_dfs;
    LogDfSpline spline;
    double max_calib_pv_err;
    uint global_newton_iters;
}

double instrument_pv(
    const(LogDfSpline)* sp,
    int val_serial,
    const(CurveInstrument)* inst
) {
    double t_end = cast(double)(inst.end_serial - val_serial) / 365.0;
    double df_end = curve_df(sp, t_end);

    if (inst.kind == InstrumentKind.DEPOSIT) {
        double alpha = year_fraction(inst.start_serial, inst.end_serial, inst.dc);
        double df_start = (inst.start_serial == val_serial)
            ? 1.0
            : curve_df(sp, cast(double)(inst.start_serial - val_serial) / 365.0);
        return df_start - df_end * (1.0 + inst.quote_rate * alpha);
    } else if (inst.kind == InstrumentKind.FRA) {
        double t_start = cast(double)(inst.start_serial - val_serial) / 365.0;
        double df_start = curve_df(sp, t_start);
        double alpha = year_fraction(inst.start_serial, inst.end_serial, inst.dc);
        return df_start - df_end * (1.0 + inst.quote_rate * alpha);
    } else {
        // Annual-pay SOFR OIS Par Swap: Float PV = 1 - P(T), Fixed PV = S * sum alpha_k P(t_k)
        int num_coupons = inst.months_tenor / 12;
        if (num_coupons < 1) num_coupons = 1;

        double annuity = 0.0;
        int prev_d = inst.start_serial;
        for (int c = 1; c <= num_coupons; c++) {
            int pay_d = add_months_mod_following(inst.start_serial, c * 12);
            double alpha = year_fraction(prev_d, pay_d, inst.dc);
            double t_pay = cast(double)(pay_d - val_serial) / 365.0;
            double df_pay = curve_df(sp, t_pay);
            annuity += alpha * df_pay;
            prev_d = pay_d;
        }
        double df_last = curve_df(sp, cast(double)(prev_d - val_serial) / 365.0);
        double df_first = (inst.start_serial == val_serial)
            ? 1.0
            : curve_df(sp, cast(double)(inst.start_serial - val_serial) / 365.0);
        return (df_first - df_last) - inst.quote_rate * annuity;
    }
}

void rebuild_curve_spline(BootstrappedCurve* c, size_t active_pillars) {
    double[MAX_PILLARS] ts;
    double[MAX_PILLARS] ys;
    ts[0] = 0.0;
    ys[0] = 0.0;
    for (size_t i = 0; i < active_pillars; i++) {
        ts[i + 1] = c.pillar_times[i];
        ys[i + 1] = c.pillar_log_dfs[i];
    }
    spline_build(&c.spline, active_pillars + 1, &ts[0], &ys[0]);
}

bool bootstrap_sofr_curve(
    int val_serial,
    size_t count,
    const(CurveInstrument)* insts,
    BootstrappedCurve* out_curve
) {
    if (count == 0 || count + 1 >= MAX_PILLARS) return false;
    out_curve.val_serial = val_serial;
    out_curve.num_pillars = count;

    // Phase 1: Sequential pillar-by-pillar stripping with safeguarded Brent/bisection-secant
    for (size_t i = 0; i < count; i++) {
        double t_i = cast(double)(insts[i].end_serial - val_serial) / 365.0;
        out_curve.pillar_times[i] = t_i;

        if (insts[i].kind == InstrumentKind.DEPOSIT) {
            double alpha = year_fraction(insts[i].start_serial, insts[i].end_serial, insts[i].dc);
            double df = 1.0 / (1.0 + insts[i].quote_rate * alpha);
            out_curve.pillar_log_dfs[i] = q_log(df);
            rebuild_curve_spline(out_curve, i + 1);
            continue;
        }

        // Initial bracket for ln P(t_i): implied rate between -2% and +20%
        double lo = -0.20 * t_i;
        double hi = 0.02 * t_i;
        double guess = (i > 0) ? (out_curve.pillar_log_dfs[i - 1] / out_curve.pillar_times[i - 1]) * t_i : -0.04 * t_i;
        if (guess < lo) lo = guess - 0.5;
        if (guess > hi) hi = guess + 0.2;

        out_curve.pillar_log_dfs[i] = lo;
        rebuild_curve_spline(out_curve, i + 1);
        double f_lo = instrument_pv(&out_curve.spline, val_serial, &insts[i]);

        out_curve.pillar_log_dfs[i] = hi;
        rebuild_curve_spline(out_curve, i + 1);
        double f_hi = instrument_pv(&out_curve.spline, val_serial, &insts[i]);

        if (f_lo * f_hi > 0.0) {
            lo = -0.35 * t_i - 0.1;
            hi = 0.10 * t_i + 0.05;
            out_curve.pillar_log_dfs[i] = lo;
            rebuild_curve_spline(out_curve, i + 1);
            f_lo = instrument_pv(&out_curve.spline, val_serial, &insts[i]);
            out_curve.pillar_log_dfs[i] = hi;
            rebuild_curve_spline(out_curve, i + 1);
            f_hi = instrument_pv(&out_curve.spline, val_serial, &insts[i]);
        }

        // Safeguarded secant + bisection
        double x = guess;
        if (x <= lo || x >= hi) x = 0.5 * (lo + hi);
        for (int iter = 0; iter < 60; iter++) {
            out_curve.pillar_log_dfs[i] = x;
            rebuild_curve_spline(out_curve, i + 1);
            double fx = instrument_pv(&out_curve.spline, val_serial, &insts[i]);
            if (q_fabs(fx) < 1e-13 || q_fabs(hi - lo) < 1e-14) break;

            if (fx * f_lo <= 0.0) {
                hi = x;
                f_hi = fx;
            } else {
                lo = x;
                f_lo = fx;
            }
            double next_x = 0.5 * (lo + hi);
            if (q_fabs(f_hi - f_lo) > 1e-15) {
                double sec_x = hi - f_hi * (hi - lo) / (f_hi - f_lo);
                if (sec_x > lo + 0.05 * (hi - lo) && sec_x < hi - 0.05 * (hi - lo)) {
                    next_x = sec_x;
                }
            }
            x = next_x;
        }
    }

    // Phase 2: Global multi-dimensional Newton-Raphson Jacobian polish
    // Resolves cross-pillar coupling induced by the cubic spline.
    double[MAX_PILLARS * MAX_PILLARS] J;
    double[MAX_PILLARS] fvec;
    double[MAX_PILLARS] rhs;
    double[MAX_PILLARS] step;

    out_curve.global_newton_iters = 0;
    for (uint g_iter = 0; g_iter < 6; g_iter++) {
        rebuild_curve_spline(out_curve, count);
        double max_err = 0.0;
        for (size_t i = 0; i < count; i++) {
            double pv = instrument_pv(&out_curve.spline, val_serial, &insts[i]);
            fvec[i] = pv;
            rhs[i] = -pv;
            double apv = q_fabs(pv);
            if (apv > max_err) max_err = apv;
        }
        out_curve.max_calib_pv_err = max_err;
        if (max_err < 1e-13) break;

        out_curve.global_newton_iters++;
        enum double eps = 1e-6;
        for (size_t j = 0; j < count; j++) {
            double orig = out_curve.pillar_log_dfs[j];
            out_curve.pillar_log_dfs[j] = orig + eps;
            rebuild_curve_spline(out_curve, count);
            for (size_t i = 0; i < count; i++) {
                double pv_p = instrument_pv(&out_curve.spline, val_serial, &insts[i]);
                J[i * count + j] = (pv_p - fvec[i]) / eps;
            }
            out_curve.pillar_log_dfs[j] = orig;
        }

        if (!solve_linear(count, &J[0], &rhs[0], &step[0])) break;
        for (size_t j = 0; j < count; j++) {
            out_curve.pillar_log_dfs[j] += step[j];
        }
    }

    rebuild_curve_spline(out_curve, count);
    double final_err = 0.0;
    for (size_t i = 0; i < count; i++) {
        double apv = q_fabs(instrument_pv(&out_curve.spline, val_serial, &insts[i]));
        if (apv > final_err) final_err = apv;
    }
    out_curve.max_calib_pv_err = final_err;
    return final_err < 1e-10;
}
