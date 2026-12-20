module main;

import bootstrap;
import daycount;
import pricing;
import qmath;
import spline;

extern(C) @nogc nothrow:

ulong fnv1a64_u64(ulong h, ulong v) {
    for (int s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211UL;
    }
    return h;
}

long quantize9(double v) {
    double s = v * 1e9;
    if (s > 9e17) s = 9e17;
    if (s < -9e17) s = -9e17;
    return cast(long)(s >= 0.0 ? s + 0.5 : s - 0.5);
}

void build_sofr_instruments(
    int val_serial,
    const(double)* quotes_17,
    CurveInstrument* out_insts
) {
    // 4 short-end Cash Deposits: 1W, 1M, 2M, 3M
    out_insts[0] = CurveInstrument(InstrumentKind.DEPOSIT, val_serial, adjust_modified_following(val_serial + 7), 0, quotes_17[0], DayCount.ACT_360);
    out_insts[1] = CurveInstrument(InstrumentKind.DEPOSIT, val_serial, add_months_mod_following(val_serial, 1), 1, quotes_17[1], DayCount.ACT_360);
    out_insts[2] = CurveInstrument(InstrumentKind.DEPOSIT, val_serial, add_months_mod_following(val_serial, 2), 2, quotes_17[2], DayCount.ACT_360);
    out_insts[3] = CurveInstrument(InstrumentKind.DEPOSIT, val_serial, add_months_mod_following(val_serial, 3), 3, quotes_17[3], DayCount.ACT_360);

    // 4 FRAs: 3x6, 6x9, 9x12, 12x15
    int d3 = add_months_mod_following(val_serial, 3);
    int d6 = add_months_mod_following(val_serial, 6);
    int d9 = add_months_mod_following(val_serial, 9);
    int d12 = add_months_mod_following(val_serial, 12);
    int d15 = add_months_mod_following(val_serial, 15);
    out_insts[4] = CurveInstrument(InstrumentKind.FRA, d3, d6, 3, quotes_17[4], DayCount.ACT_360);
    out_insts[5] = CurveInstrument(InstrumentKind.FRA, d6, d9, 3, quotes_17[5], DayCount.ACT_360);
    out_insts[6] = CurveInstrument(InstrumentKind.FRA, d9, d12, 3, quotes_17[6], DayCount.ACT_360);
    out_insts[7] = CurveInstrument(InstrumentKind.FRA, d12, d15, 3, quotes_17[7], DayCount.ACT_360);

    // 9 Par OIS SOFR Swaps: 2Y, 3Y, 4Y, 5Y, 7Y, 10Y, 15Y, 20Y, 30Y
    static immutable int[9] swap_years = [2, 3, 4, 5, 7, 10, 15, 20, 30];
    for (size_t k = 0; k < 9; k++) {
        int m = swap_years[k] * 12;
        int end_d = add_months_mod_following(val_serial, m);
        out_insts[8 + k] = CurveInstrument(InstrumentKind.OIS_SWAP, val_serial, end_d, m, quotes_17[8 + k], DayCount.ACT_360);
    }
}

ulong benchmark() {
    int val_serial = date_to_serial(2025, 3, 3);

    // 4 realistic USD SOFR yield curve regimes:
    //  0: Normal upward-sloping curve
    //  1: Inverted Fed-tightening curve
    //  2: Steepener / rate-cut cycle
    //  3: Humped belly-stress curve
    static immutable double[17][4] regimes = [
        [0.0432, 0.0435, 0.0438, 0.0442,  0.0446, 0.0451, 0.0456, 0.0460,  0.0452, 0.0448, 0.0447, 0.0450, 0.0458, 0.0468, 0.0475, 0.0478, 0.0472],
        [0.0535, 0.0536, 0.0534, 0.0528,  0.0510, 0.0485, 0.0458, 0.0432,  0.0425, 0.0402, 0.0390, 0.0385, 0.0388, 0.0395, 0.0402, 0.0404, 0.0398],
        [0.0325, 0.0328, 0.0332, 0.0338,  0.0345, 0.0358, 0.0372, 0.0386,  0.0398, 0.0415, 0.0432, 0.0448, 0.0472, 0.0496, 0.0514, 0.0522, 0.0520],
        [0.0465, 0.0472, 0.0482, 0.0492,  0.0504, 0.0512, 0.0508, 0.0496,  0.0482, 0.0465, 0.0456, 0.0452, 0.0448, 0.0444, 0.0438, 0.0430, 0.0418],
    ];

    ulong checksum = 14695981039346656037UL;
    CurveInstrument[17] insts;
    BootstrappedCurve curve;

    for (size_t r = 0; r < 4; r++) {
        build_sofr_instruments(val_serial, &regimes[r][0], &insts[0]);
        if (!bootstrap_sofr_curve(val_serial, 17, &insts[0], &curve)) {
            return 0xDEAD000100000000UL | r;
        }
        if (curve.max_calib_pv_err > 1e-10) {
            return 0xDEAD000200000000UL | r;
        }

        // Sample dense curve grid: zero rates, discount factors, instantaneous forwards
        for (int m = 1; m <= 360; m += 3) {
            double t = cast(double)m / 12.0;
            double df = curve_df(&curve.spline, t);
            double zr = curve_zero_rate(&curve.spline, t);
            double fwd = curve_inst_fwd(&curve.spline, t);
            if (df <= 0.0 || df > 1.01 || fwd <= 0.0) {
                return 0xDEAD000300000000UL | (r << 12) | cast(ulong)m;
            }
            checksum = fnv1a64_u64(checksum, cast(ulong)quantize9(df));
            checksum = fnv1a64_u64(checksum, cast(ulong)quantize9(zr));
            checksum = fnv1a64_u64(checksum, cast(ulong)quantize9(fwd));
        }

        // Forward par swap rates (1Y1Y, 2Y1Y, 5Y5Y, 10Y10Y)
        static immutable int[4] f_starts = [12, 24, 60, 120];
        static immutable int[4] f_tenors = [12, 12, 60, 120];
        for (size_t f = 0; f < 4; f++) {
            double fs = forward_par_swap_rate(&curve, f_starts[f], f_tenors[f]);
            checksum = fnv1a64_u64(checksum, cast(ulong)quantize9(fs));
        }

        // Price off-the-run amortizing swap book & compute Key-Rate DV01s across pillars
        double book_pv =
            price_amortizing_swap(&curve, 0, 7, 0.0425, 10_000_000.0) +
            price_amortizing_swap(&curve, 24, 10, 0.0450, 15_000_000.0) -
            price_amortizing_swap(&curve, 60, 15, 0.0460, 8_000_000.0);
        checksum = fnv1a64_u64(checksum, cast(ulong)quantize9(book_pv * 1e-4));

        // Key-rate DV01 across 8 key pillars (3M, 12x15, 2Y, 5Y, 7Y, 10Y, 20Y, 30Y)
        static immutable size_t[8] kr_idxs = [3, 7, 8, 11, 12, 13, 15, 16];
        for (size_t k = 0; k < 8; k++) {
            double kr01 = compute_key_rate_dv01(val_serial, 17, &insts[0], kr_idxs[k], book_pv);
            checksum = fnv1a64_u64(checksum, cast(ulong)quantize9(kr01));
        }
    }

    return checksum;
}
