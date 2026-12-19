//! polyhedral-fourier-motzkin: Fourier-Motzkin & Pugh Omega Integer Dependence Test.

mod constraint;
mod dependence;
mod omega;
mod simd;

use xxhash_rust::xxh64::xxh64;

use crate::dependence::{brute_force_sat, build_dependence_suite, DepTestCase};
use crate::omega::{solve_omega_sat, OmegaStats};

/// Tail-recursive suite driver so `+tail-call` emits Wasm 3.0 `return_call`.
#[inline(never)]
fn run_cases_tail(cases: &[DepTestCase], idx: usize, acc: u64) -> u64 {
    if idx >= cases.len() {
        return acc;
    }
    let tc = &cases[idx];
    let mut stats = OmegaStats::default();
    let sat = solve_omega_sat(tc.sys.clone(), 0, &mut stats);

    if sat != tc.expected_sat {
        core::arch::wasm32::unreachable();
    }
    if let Some((lo, hi)) = tc.brute_box {
        let bf = brute_force_sat(&tc.sys, lo, hi);
        if bf != sat {
            core::arch::wasm32::unreachable();
        }
    }

    let words = [
        tc.tag,
        if sat { 1u64 } else { 0u64 },
        stats.eq_eliminations as u64,
        stats.mod_hat_steps as u64,
        stats.fm_projections as u64,
        stats.dark_shadow_hits as u64,
        stats.gray_splinters as u64,
        stats.max_depth as u64,
        tc.sys.ineqs.iter().map(|r| r.abs_sum()).sum::<u64>(),
    ];
    let mut bytes = [0u8; 72];
    for (k, &w) in words.iter().enumerate() {
        bytes[k * 8..(k + 1) * 8].copy_from_slice(&w.to_le_bytes());
    }
    let next_acc = xxh64(&bytes, acc ^ 0x9E37_79B9_7F4A_7C15);
    run_cases_tail(cases, idx + 1, next_acc)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let cases = build_dependence_suite();
    run_cases_tail(&cases, 0, 0x0FE6_A7E5_7000_0001)
}
