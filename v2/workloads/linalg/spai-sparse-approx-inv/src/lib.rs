//! SPAI Frobenius-norm sparse approximate inverse preconditioner workload.

mod csr;
mod qr_local;
mod simd_ops;
mod spai;

use csr::{gen_convection_diffusion_2d, gen_diffusion_3d, gen_unstructured_nonsymmetric, CsrMatrix};
use spai::{build_spai, solve_right_preconditioned_bicgstab, SpaiConfig};
use xxhash_rust::xxh3::xxh3_64;

fn hash_f64_slice(acc: &mut Vec<u8>, vals: &[f64]) {
    for &v in vals {
        // Quantize to 1e-9 precision to avoid ULP drift while preserving high sensitivity
        let q = libm::round(v * 1_000_000_000.0) as i64;
        acc.extend_from_slice(&q.to_le_bytes());
    }
}

fn run_spai_case(a_csr: &CsrMatrix, cfg: &SpaiConfig, buf: &mut Vec<u8>) {
    let a_csc = a_csr.to_csc();
    let (m_csc, stats) = build_spai(a_csr, &a_csc, cfg);
    let m_csr = m_csc.to_csr();

    // Measure ||A*M - I||_F directly
    let frob_err = a_csr.frobenius_am_minus_i(&m_csc);

    // Build deterministic RHS b and solve A*x = b via SPAI-preconditioned BiCGSTAB
    let n = a_csr.nrows;
    let mut b = vec![0.0f64; n];
    for i in 0..n {
        let phase = (i as f64) * 0.173;
        b[i] = libm::sin(phase) + 0.35 * libm::cos(phase * 2.3);
    }
    let (iters, rel_res, x) = solve_right_preconditioned_bicgstab(a_csr, &m_csr, &b, 1e-10, 120);

    buf.extend_from_slice(&(stats.total_nnz as u64).to_le_bytes());
    buf.extend_from_slice(&(iters as u64).to_le_bytes());
    hash_f64_slice(buf, &[stats.mean_res_norm, stats.max_res_norm, frob_err, rel_res]);
    for &c in &m_csr.col_idx {
        buf.extend_from_slice(&(c as u32).to_le_bytes());
    }
    hash_f64_slice(buf, &m_csr.values);
    hash_f64_slice(buf, &x);
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut digest_buf = Vec::with_capacity(65536);

    // Case 1: 2D 16x16 anisotropic convection-diffusion 9-point stencil (N = 256)
    let a1 = gen_convection_diffusion_2d(16, 16, 2.4);
    let cfg1 = SpaiConfig {
        eps: 0.22,
        max_aug_steps: 4,
        max_nnz_per_col: 14,
        add_per_step: 3,
    };
    run_spai_case(&a1, &cfg1, &mut digest_buf);

    // Case 2: 3D 6x6x6 diffusion-reaction 7-point stencil (N = 216)
    let a2 = gen_diffusion_3d(6, 6, 6, 0.35);
    let cfg2 = SpaiConfig {
        eps: 0.25,
        max_aug_steps: 4,
        max_nnz_per_col: 14,
        add_per_step: 3,
    };
    run_spai_case(&a2, &cfg2, &mut digest_buf);

    // Case 3: Unstructured nonsymmetric sparse system (N = 180)
    let a3 = gen_unstructured_nonsymmetric(180, 0x51A1_C0DE_2026_0003);
    let cfg3 = SpaiConfig {
        eps: 0.18,
        max_aug_steps: 5,
        max_nnz_per_col: 16,
        add_per_step: 3,
    };
    run_spai_case(&a3, &cfg3, &mut digest_buf);

    xxh3_64(&digest_buf)
}
