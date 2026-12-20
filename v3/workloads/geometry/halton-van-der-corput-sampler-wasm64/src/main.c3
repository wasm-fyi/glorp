module main;

import halton;
import integrator;

fn ulong fnv1a64_u64(ulong h, ulong v) {
    for (uint s = 0; s < 64; s += 8) {
        h ^= (v >> s) & 0xff;
        h *= 1099511628211;
    }
    return h;
}

fn ulong quantize(double v) {
    if (v < 0.0) v = 0.0;
    return (ulong)(v * 1000000000.0 + 0.5);
}

fn ulong benchmark() @export("benchmark") {
    ulong h = 14695981039346656037;

    QmcReport rep = integrator::run_qmc_suite();
    h = fnv1a64_u64(h, quantize(rep.circle_est));
    h = fnv1a64_u64(h, quantize(rep.poly_4d_est));
    h = fnv1a64_u64(h, quantize(rep.sobol_g_8d_est));
    h = fnv1a64_u64(h, quantize(rep.ball_12d_est));
    h = fnv1a64_u64(h, rep.strata_chi2_q);
    h = fnv1a64_u64(h, (ulong)rep.active_strata);

    // Also hash a 16D unscrambled & scrambled sequence tail for full prime-base coverage
    HaltonSampler s;
    halton::sampler_init(&s, 16);
    double[halton::MAX_DIMS] pt;
    for (ulong idx = 10000; idx < 10256; idx++) {
        halton::halton_sample(&s, idx, &pt[0], false);
        for (uint d = 0; d < 16; d++) {
            h = fnv1a64_u64(h, quantize(pt[d]));
        }
        halton::halton_sample(&s, idx, &pt[0], true);
        for (uint d = 0; d < 16; d++) {
            h = fnv1a64_u64(h, quantize(pt[d]));
        }
    }

    return h;
}
