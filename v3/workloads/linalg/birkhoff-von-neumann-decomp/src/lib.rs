mod bipartite;
mod bvn;
mod sinkhorn;

use bvn::{decompose_bvn, BvnResult};
use sinkhorn::{synthesize_planted_mixture, synthesize_sinkhorn_matrix, KernelKind};

#[inline]
fn fnv_mix(mut h: u64, v: u64) -> u64 {
    h ^= v;
    h = h.wrapping_mul(0x1000_0000_01b3);
    h
}

#[inline]
fn quantize_f64(v: f64, scale: f64) -> u64 {
    if !v.is_finite() {
        return 0;
    }
    ((v * scale).round() as i64) as u64
}

fn fold_bvn_result(mut acc: u64, n: usize, res: &BvnResult) -> u64 {
    acc = fnv_mix(acc, n as u64);
    acc = fnv_mix(acc, res.terms.len() as u64);
    acc = fnv_mix(acc, res.num_iterations as u64);
    acc = fnv_mix(acc, res.hopcroft_karp_calls as u64);
    acc = fnv_mix(acc, res.cycle_improvements as u64);
    acc = fnv_mix(acc, res.support_nnz as u64);

    // Enforce mathematical invariants: sum(theta_k) == 1.0, Frobenius error < 1e-6, doubly-stochastic marginals
    assert!((res.total_weight - 1.0).abs() < 1e-6);
    assert!(res.frob_error < 1e-6 && res.max_entry_error < 1e-6);
    assert!(res.max_marginal_error < 1e-6);
    acc = fnv_mix(acc, 7u64);

    acc = fnv_mix(acc, quantize_f64(res.total_weight, 1_000_000.0));
    acc = fnv_mix(acc, quantize_f64(res.frob_error, 1_000_000.0));
    acc = fnv_mix(acc, quantize_f64(res.max_entry_error, 1_000_000.0));
    acc = fnv_mix(acc, quantize_f64(res.max_marginal_error, 1_000_000.0));
    acc = fnv_mix(acc, res.simd_metric_hash);

    for term in &res.terms {
        acc = fnv_mix(acc, quantize_f64(term.weight, 100_000.0));
        for &col in &term.perm {
            acc = fnv_mix(acc, col as u64);
        }
    }
    acc
}

/// Pure, idempotent Wasm 3.0 Birkhoff-von Neumann convex permutation decomposition benchmark.
#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut acc: u64 = 0xcbf2_9ce4_8422_2325;

    // Suite 1: Sinkhorn-Knopp scaled sparse structured kernel matrices (16x16, 24x24, 32x32)
    let sinkhorn_cases = [
        (16usize, KernelKind::GaussianRbf, 0x51a0_0016u64),
        (24usize, KernelKind::CyclicGibbs, 0x51a0_0024u64),
        (32usize, KernelKind::ClusterBridge, 0x51a0_0032u64),
    ];

    for (idx, &(n, kind, seed)) in sinkhorn_cases.iter().enumerate() {
        let sk = synthesize_sinkhorn_matrix(n, kind, seed);
        acc = fnv_mix(acc, idx as u64);
        acc = fnv_mix(acc, sk.iters as u64);
        acc = fnv_mix(acc, quantize_f64(sk.max_row_err, 1_000_000.0));
        acc = fnv_mix(acc, quantize_f64(sk.max_col_err, 1_000_000.0));

        let bvn = decompose_bvn(&sk.matrix);
        acc = fold_bvn_result(acc, n, &bvn);
    }

    // Suite 2: Planted sparse convex permutation mixtures (16x16, 24x24, 32x32)
    let mixture_cases = [
        (16usize, 8usize, 0xb7a0_0016u64),
        (24usize, 12usize, 0xb7a0_0024u64),
        (32usize, 16usize, 0xb7a0_0032u64),
    ];

    for (idx, &(n, num_perms, seed)) in mixture_cases.iter().enumerate() {
        let mat = synthesize_planted_mixture(n, num_perms, seed);
        acc = fnv_mix(acc, (idx + 10) as u64);
        let bvn = decompose_bvn(&mat);
        acc = fold_bvn_result(acc, n, &bvn);
    }

    acc
}
