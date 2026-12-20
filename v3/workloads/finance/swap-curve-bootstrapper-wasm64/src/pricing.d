module pricing;

import bootstrap;
import daycount;
import qmath;
import spline;

extern(C) @nogc nothrow:

/// Computes par forward swap rate starting at `start_months` for tenor `tenor_months`.
double forward_par_swap_rate(
    const(BootstrappedCurve)* curve,
    int start_months,
    int tenor_months
) {
    int start_d = add_months_mod_following(curve.val_serial, start_months);
    int years = tenor_months / 12;
    if (years < 1) years = 1;

    double t_start = cast(double)(start_d - curve.val_serial) / 365.0;
    double df_start = curve_df(&curve.spline, t_start);

    double annuity = 0.0;
    int prev_d = start_d;
    for (int k = 1; k <= years; k++) {
        int pay_d = add_months_mod_following(start_d, k * 12);
        double alpha = year_fraction(prev_d, pay_d, DayCount.ACT_360);
        double t_pay = cast(double)(pay_d - curve.val_serial) / 365.0;
        annuity += alpha * curve_df(&curve.spline, t_pay);
        prev_d = pay_d;
    }
    double df_end = curve_df(&curve.spline, cast(double)(prev_d - curve.val_serial) / 365.0);
    return annuity > 1e-14 ? (df_start - df_end) / annuity : 0.0;
}

/// Prices an amortizing off-the-run receiver swap ($10M initial notional, linear step-down).
double price_amortizing_swap(
    const(BootstrappedCurve)* curve,
    int start_months,
    int years,
    double fixed_coupon,
    double notional
) {
    int start_d = add_months_mod_following(curve.val_serial, start_months);
    int prev_d = start_d;
    double pv = 0.0;

    for (int k = 1; k <= years; k++) {
        int pay_d = add_months_mod_following(start_d, k * 12);
        double period_notional = notional * (1.0 - 0.5 * cast(double)(k - 1) / cast(double)years);
        double alpha = year_fraction(prev_d, pay_d, DayCount.ACT_360);

        double t0 = cast(double)(prev_d - curve.val_serial) / 365.0;
        double t1 = cast(double)(pay_d - curve.val_serial) / 365.0;
        double df0 = curve_df(&curve.spline, t0);
        double df1 = curve_df(&curve.spline, t1);

        double fwd_rate = ((df0 / df1) - 1.0) / alpha;
        // Receiver: +fixed - float
        pv += period_notional * alpha * (fixed_coupon - fwd_rate) * df1;
        prev_d = pay_d;
    }
    return pv;
}

/// Computes Key-Rate DV01 (change in portfolio PV for +1 bp bump to calibration pillar `k`)
/// by bumping quote `k` by +1 bp, re-bootstrapping, and re-pricing the test swap book.
double compute_key_rate_dv01(
    int val_serial,
    size_t count,
    const(CurveInstrument)* base_insts,
    size_t bump_idx,
    double base_book_pv
) {
    CurveInstrument[MAX_PILLARS] bumped;
    for (size_t i = 0; i < count; i++) {
        bumped[i] = base_insts[i];
    }
    bumped[bump_idx].quote_rate += 0.0001; // +1 bp

    BootstrappedCurve bc;
    if (!bootstrap_sofr_curve(val_serial, count, &bumped[0], &bc)) {
        return 0.0;
    }

    double pv_bumped =
        price_amortizing_swap(&bc, 0, 7, 0.0425, 10_000_000.0) +
        price_amortizing_swap(&bc, 24, 10, 0.0450, 15_000_000.0) -
        price_amortizing_swap(&bc, 60, 15, 0.0460, 8_000_000.0);

    return pv_bumped - base_book_pv;
}
