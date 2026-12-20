module main;

import math_util;
import fem_poisson;
import stiff_kinetics;
import fft_poisson3d;
import chudnovsky_bignum;
import clifford_stabilizer;

fn ulong benchmark() @export("benchmark") {
    ulong h_fem = fem_poisson::run_fem_poisson();
    if ((h_fem >> 48) == 0xDEADUL) return h_fem;

    ulong h_ode = stiff_kinetics::run_stiff_kinetics();
    if ((h_ode >> 48) == 0xDEADUL) return h_ode;

    ulong h_fft = fft_poisson3d::run_fft_poisson3d();
    if ((h_fft >> 48) == 0xDEADUL) return h_fft;

    ulong h_pi = chudnovsky_bignum::run_chudnovsky_pi();
    if ((h_pi >> 48) == 0xDEADUL) return h_pi;

    ulong h_q = clifford_stabilizer::run_clifford_stabilizer();
    if ((h_q >> 48) == 0xDEADUL) return h_q;

    ulong acc = math_util::fnv1a_init();
    acc = math_util::fnv1a_u64(acc, h_fem);
    acc = math_util::fnv1a_u64(acc, h_ode);
    acc = math_util::fnv1a_u64(acc, h_fft);
    acc = math_util::fnv1a_u64(acc, h_pi);
    acc = math_util::fnv1a_u64(acc, h_q);
    return acc;
}
