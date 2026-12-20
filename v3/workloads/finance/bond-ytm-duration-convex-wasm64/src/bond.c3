module bond;

import bmath;

const uint MAX_FLOWS = 128;

struct CashFlow {
    double time_years;
    double amount;
}

struct BondSpec {
    double face_value;
    double coupon_rate;
    uint   freq;
    uint   total_periods;
    double first_period_frac; /* fraction of a coupon period until next coupon in (0, 1] */
    double clean_price;
}

struct BondAnalytics {
    double dirty_price;
    double accrued_interest;
    double ytm;
    double macaulay_duration;
    double modified_duration;
    double dv01;
    double convexity;
    double shock_up_50bp_est;
    double shock_dn_50bp_exact;
    uint   newton_iters;
}

struct Schedule {
    CashFlow[MAX_FLOWS] flows;
    uint count;
}

fn void build_schedule(BondSpec* spec, Schedule* sched, double* accrued_out) {
    sched.count = 0;
    double f = (double)spec.freq;
    double coupon = spec.face_value * spec.coupon_rate / f;
    *accrued_out = coupon * (1.0 - spec.first_period_frac);

    uint n = spec.total_periods;
    if (n > MAX_FLOWS) n = MAX_FLOWS;
    for (uint k = 0; k < n; k++) {
        double t = (spec.first_period_frac + (double)k) / f;
        double amt = coupon;
        if (k + 1 == n) amt += spec.face_value;
        sched.flows[sched.count].time_years = t;
        sched.flows[sched.count].amount = amt;
        sched.count++;
    }
}

fn void eval_price_derivs(Schedule* sched, uint freq, double y, double* price, double* d1, double* d2) {
    double f = (double)freq;
    double base = 1.0 + y / f;
    double inv_base = 1.0 / base;
    double p = 0.0;
    double dp = 0.0;
    double d2p = 0.0;

    for (uint i = 0; i < sched.count; i++) {
        double t = sched.flows[i].time_years;
        double cf = sched.flows[i].amount;
        double m = f * t;
        double df = bmath::pow_pos(base, -m);
        double pv = cf * df;
        p += pv;
        dp += -t * pv * inv_base;
        d2p += t * (t + 1.0 / f) * pv * inv_base * inv_base;
    }
    *price = p;
    *d1 = dp;
    *d2 = d2p;
}

fn double eval_price_only(Schedule* sched, uint freq, double y) {
    double p, d1, d2;
    eval_price_derivs(sched, freq, y, &p, &d1, &d2);
    return p;
}

fn void analyze_bond(BondSpec* spec, BondAnalytics* out) {
    Schedule sched;
    double accrued = 0.0;
    build_schedule(spec, &sched, &accrued);
    double dirty = spec.clean_price + accrued;

    /* Safeguarded Newton-Raphson for YTM in [-0.05, 0.50] */
    double lo = -0.05;
    double hi = 0.50;
    double y = spec.coupon_rate > 0.01 ? spec.coupon_rate : 0.04;
    uint iters = 0;

    for (uint iter = 0; iter < 64; iter++) {
        iters++;
        double p, dp, d2p;
        eval_price_derivs(&sched, spec.freq, y, &p, &dp, &d2p);
        double diff = p - dirty;
        if (bmath::fabs(diff) < 1e-10) break;

        if (diff > 0.0) {
            lo = y;
        } else {
            hi = y;
        }

        double y_next = bmath::fabs(dp) > 1e-12 ? (y - diff / dp) : (0.5 * (lo + hi));
        if (y_next <= lo || y_next >= hi) {
            y_next = 0.5 * (lo + hi);
        }
        if (bmath::fabs(y_next - y) < 1e-12) {
            y = y_next;
            break;
        }
        y = y_next;
    }

    double p_final, dp, d2p;
    eval_price_derivs(&sched, spec.freq, y, &p_final, &dp, &d2p);

    double mod_dur = -dp / p_final;
    double mac_dur = mod_dur * (1.0 + y / (double)spec.freq);
    double dv01 = -dp * 0.0001;
    double convexity = d2p / p_final;

    double dy = 0.005; /* +50 bps */
    double est_up = p_final * (1.0 - mod_dur * dy + 0.5 * convexity * dy * dy);
    double exact_dn = eval_price_only(&sched, spec.freq, y - dy);

    out.dirty_price = dirty;
    out.accrued_interest = accrued;
    out.ytm = y;
    out.macaulay_duration = mac_dur;
    out.modified_duration = mod_dur;
    out.dv01 = dv01;
    out.convexity = convexity;
    out.shock_up_50bp_est = est_up;
    out.shock_dn_50bp_exact = exact_dn;
    out.newton_iters = iters;
}
