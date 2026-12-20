module main;

import mem;
import math_rng;
import linalg;
import rsvd;

// Generates an m x n matrix with planted rank `true_rank` + spectrum decay + small Gaussian noise.
fn void build_spectral_matrix(double* a, usz m, usz n, usz true_rank, bool exp_decay, double noise, ulong* rng) {
    usz mark = mem::arena_mark();
    double* u = mem::alloc_doubles(m * true_rank);
    double* v = mem::alloc_doubles(n * true_rank);

    for (usz i = 0; i < m * true_rank; i++) u[i] = math_rng::rand_normal(rng);
    for (usz i = 0; i < n * true_rank; i++) v[i] = math_rng::rand_normal(rng);
    linalg::qr_orthonormalize(u, m, true_rank);
    linalg::qr_orthonormalize(v, n, true_rank);

    for (usz i = 0; i < m * n; i++) a[i] = noise * math_rng::rand_normal(rng);

    for (usz r = 0; r < true_rank; r++) {
        double sig = exp_decay
            ? 12.0 * (1.0 / (double)((ulong)1 << (uint)(r / 2)))
            : 18.0 / ((double)(r + 1) * math_rng::sqrt_d((double)(r + 1)));
        for (usz i = 0; i < m; i++) {
            double ui = u[i * true_rank + r] * sig;
            for (usz j = 0; j < n; j++) {
                a[i * n + j] += ui * v[j * true_rank + r];
            }
        }
    }
    mem::arena_restore(mark);
}

fn ulong run_rsvd_case(usz m, usz n, usz k, usz p, int q_iters, bool exp_decay, double noise, ulong* rng, ulong acc) {
    double* a = mem::alloc_doubles(m * n);
    double* u_k = mem::alloc_doubles(m * k);
    double* s_k = mem::alloc_doubles(k);
    double* v_k = mem::alloc_doubles(n * k);

    build_spectral_matrix(a, m, n, k + 2, exp_decay, noise, rng);
    RsvdResult res = rsvd::randomized_svd(a, m, n, k, p, q_iters, rng, u_k, s_k, v_k);

    if (res.ortho_err > 1.0e-11 || res.rel_frob_err > 0.25) {
        return 0xDEAD800000000001;
    }

    ulong h = acc;
    h = math_rng::fnv1a64_u64(h, (ulong)res.jacobi_sweeps);
    h = math_rng::quantize_hash(h, res.rel_frob_err, 1.0e8);
    h = math_rng::quantize_hash(h, res.ortho_err, 1.0e13);
    h = math_rng::quantize_hash(h, res.tail_energy_ratio, 1.0e8);

    for (usz r = 0; r < k; r++) {
        h = math_rng::quantize_hash(h, s_k[r], 1.0e6);
    }
    for (usz i = 0; i < m * k; i += 29) {
        h = math_rng::quantize_hash(h, math_rng::abs_d(u_k[i]), 1.0e6);
    }
    for (usz i = 0; i < n * k; i += 23) {
        h = math_rng::quantize_hash(h, math_rng::abs_d(v_k[i]), 1.0e6);
    }
    return h;
}

fn ulong benchmark() @export("benchmark") {
    mem::arena_reset();
    ulong rng = 0x48414C4B4F535644;
    ulong acc = 14695981039346656037;

    // Case 1: 96x64 matrix with exponential singular spectrum decay, rank-12, p=6, q=2 power iters
    acc = run_rsvd_case(96, 64, 12, 6, 2, true, 1.0e-3, &rng, acc);
    if ((acc >> 32) == 0xDEAD8000) return acc;

    // Case 2: 72x48 matrix with slower polynomial decay, rank-10, p=6, q=2 power iters
    acc = run_rsvd_case(72, 48, 10, 6, 2, false, 2.0e-3, &rng, acc);
    if ((acc >> 32) == 0xDEAD8000) return acc;

    return acc;
}
