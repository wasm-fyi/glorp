module main;

import bond;
import bmath;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xFF;
        h *= 1099511628211;
    }
    return h;
}

fn ulong quant_f64(double x) {
    long q = (long)(x * 1000000.0 + (x >= 0.0 ? 0.5 : -0.5));
    return (ulong)q;
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;

    BondSpec[8] base_bonds = {
        { 100.0, 0.045, 2,  4, 1.00,  99.25 },
        { 100.0, 0.052, 2, 10, 0.75, 103.40 },
        { 100.0, 0.038, 2, 20, 0.40,  91.85 },
        { 100.0, 0.060, 2, 40, 0.85, 112.60 },
        { 100.0, 0.042, 2, 60, 0.50,  87.30 },
        { 1000.0, 0.055, 4, 28, 0.65, 1042.50 },
        { 100.0, 0.000, 2, 20, 1.00,  61.03 }, /* 10y zero-coupon */
        { 100.0, 0.075, 1, 15, 0.30, 118.90 },
    };

    /* Sweep clean-price perturbations across the 8 benchmark bonds */
    for (int shock = -6; shock <= 6; shock++) {
        double mult = 1.0 + (double)shock * 0.015;
        for (uint i = 0; i < 8; i++) {
            BondSpec spec = base_bonds[i];
            spec.clean_price *= mult;
            BondAnalytics res;
            bond::analyze_bond(&spec, &res);

            h = fnv1a64_u64(h, quant_f64(res.ytm));
            h = fnv1a64_u64(h, quant_f64(res.macaulay_duration));
            h = fnv1a64_u64(h, quant_f64(res.modified_duration));
            h = fnv1a64_u64(h, quant_f64(res.dv01));
            h = fnv1a64_u64(h, quant_f64(res.convexity));
            h = fnv1a64_u64(h, quant_f64(res.shock_up_50bp_est));
            h = fnv1a64_u64(h, quant_f64(res.shock_dn_50bp_exact));
            h = fnv1a64_u64(h, (ulong)res.newton_iters);
        }
    }

    return h;
}
