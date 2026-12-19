mod aig;
mod cdcl;
mod tseitin;

use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;
use xxhash_rust::xxh64::xxh64;

use crate::aig::{
    build_array_multiplier, build_barrel_shifter, build_csa_multiplier, build_decoder_shifter,
    build_kogge_stone_adder, build_ripple_adder, Aig, AigLit,
};
use crate::cdcl::{solve_cnf, SatResult};
use crate::tseitin::encode_miter_tseitin;

struct EquivCase {
    expect_equiv: bool,
    n_nodes: u32,
    strash_hits: u32,
    cnf_vars: u32,
    cnf_clauses: u32,
    decisions: u32,
    conflicts: u32,
    assign_sig: u32,
    cex_sig: u64,
}

fn run_single_equiv_case(stage: u32) -> EquivCase {
    match stage {
        0 => {
            // 12-bit Ripple-Carry Adder == Kogge-Stone Parallel Prefix Adder
            let w = 12usize;
            let mut aig = Aig::new(2 * w + 1);
            let a = aig.pis[0..w].to_vec();
            let b = aig.pis[w..2 * w].to_vec();
            let cin = aig.pis[2 * w];
            let out1 = build_ripple_adder(&mut aig, &a, &b, cin, false);
            let out2 = build_kogge_stone_adder(&mut aig, &a, &b, cin);
            check_miter(&mut aig, &out1, &out2, true)
        }
        1 => {
            // 16-bit Ripple-Carry Adder == Kogge-Stone Parallel Prefix Adder
            let w = 16usize;
            let mut aig = Aig::new(2 * w + 1);
            let a = aig.pis[0..w].to_vec();
            let b = aig.pis[w..2 * w].to_vec();
            let cin = aig.pis[2 * w];
            let out1 = build_ripple_adder(&mut aig, &a, &b, cin, false);
            let out2 = build_kogge_stone_adder(&mut aig, &a, &b, cin);
            check_miter(&mut aig, &out1, &out2, true)
        }
        2 => {
            // 5x5 Shift-Add Array Multiplier == Carry-Save Kogge-Stone Multiplier
            let w = 5usize;
            let mut aig = Aig::new(2 * w);
            let a = aig.pis[0..w].to_vec();
            let b = aig.pis[w..2 * w].to_vec();
            let out1 = build_array_multiplier(&mut aig, &a, &b);
            let out2 = build_csa_multiplier(&mut aig, &a, &b, false);
            check_miter(&mut aig, &out1, &out2, true)
        }
        3 => {
            // 16-bit Barrel Shifter == 16-bit Decoder-Mux Shifter
            let mut aig = Aig::new(20);
            let data = aig.pis[0..16].to_vec();
            let shamt = aig.pis[16..20].to_vec();
            let out1 = build_barrel_shifter(&mut aig, &data, &shamt);
            let out2 = build_decoder_shifter(&mut aig, &data, &shamt);
            check_miter(&mut aig, &out1, &out2, true)
        }
        4 => {
            // Fault-injected 12-bit Adder (non-equivalent -> must yield verified SAT counterexample!)
            let w = 12usize;
            let mut aig = Aig::new(2 * w + 1);
            let a = aig.pis[0..w].to_vec();
            let b = aig.pis[w..2 * w].to_vec();
            let cin = aig.pis[2 * w];
            let out1 = build_ripple_adder(&mut aig, &a, &b, cin, true);
            let out2 = build_kogge_stone_adder(&mut aig, &a, &b, cin);
            check_miter(&mut aig, &out1, &out2, false)
        }
        _ => {
            // Fault-injected 5x5 Multiplier (non-equivalent -> verified SAT counterexample!)
            let w = 5usize;
            let mut aig = Aig::new(2 * w);
            let a = aig.pis[0..w].to_vec();
            let b = aig.pis[w..2 * w].to_vec();
            let out1 = build_array_multiplier(&mut aig, &a, &b);
            let out2 = build_csa_multiplier(&mut aig, &a, &b, true);
            check_miter(&mut aig, &out1, &out2, false)
        }
    }
}

fn check_miter(
    aig: &mut Aig,
    out_a: &[AigLit],
    out_b: &[AigLit],
    expect_equiv: bool,
) -> EquivCase {
    let miter = aig.build_miter(out_a, out_b);
    let cnf = encode_miter_tseitin(aig, miter);
    let (sat_res, stats) = solve_cnf(cnf.num_vars, &cnf.clauses);

    let mut cex_sig = 0u64;
    match (expect_equiv, sat_res) {
        (true, SatResult::Unsat) => {
            // Also spot-check random simulation equivalence via ChaCha8Rng
            let mut rng = ChaCha8Rng::seed_from_u64(0xA1675E171D000001);
            let mut pi_vals = vec![false; aig.pis.len()];
            for _ in 0..8 {
                let mut r = rng.next_u64();
                for p in &mut pi_vals {
                    *p = (r & 1) != 0;
                    r >>= 1;
                    if r == 0 {
                        r = rng.next_u64();
                    }
                }
                let va = aig.simulate(&pi_vals, out_a);
                let vb = aig.simulate(&pi_vals, out_b);
                if va != vb {
                    core::arch::wasm32::unreachable();
                }
            }
        }
        (false, SatResult::Sat(model)) => {
            let pi_vals: Vec<bool> = cnf
                .pi_to_cnf
                .iter()
                .map(|&v| model[(v - 1) as usize])
                .collect();
            let va = aig.simulate(&pi_vals, out_a);
            let vb = aig.simulate(&pi_vals, out_b);
            if va == vb {
                core::arch::wasm32::unreachable();
            }
            cex_sig = pi_vals
                .iter()
                .enumerate()
                .fold(0x9E37_79B9_7F4A_7C15u64, |acc, (i, &b)| {
                    acc ^ ((b as u64) << (i & 63))
                });
        }
        _ => core::arch::wasm32::unreachable(),
    }

    EquivCase {
        expect_equiv,
        n_nodes: aig.nodes.len() as u32,
        strash_hits: aig.strash_hits,
        cnf_vars: cnf.num_vars,
        cnf_clauses: cnf.clauses.len() as u32,
        decisions: stats.decisions,
        conflicts: stats.conflicts,
        assign_sig: stats.assign_sig,
        cex_sig,
    }
}

#[inline(never)]
fn run_suite_tail(stage: u32, acc: u64) -> u64 {
    if stage >= 6 {
        return acc;
    }
    let res = run_single_equiv_case(stage);
    let words = [
        stage as u64,
        res.expect_equiv as u64,
        res.n_nodes as u64,
        res.strash_hits as u64,
        res.cnf_vars as u64,
        res.cnf_clauses as u64,
        res.decisions as u64,
        res.conflicts as u64,
        res.assign_sig as u64,
        res.cex_sig,
    ];
    let mut buf = [0u8; 80];
    for (i, &w) in words.iter().enumerate() {
        buf[i * 8..(i + 1) * 8].copy_from_slice(&w.to_le_bytes());
    }
    let next_acc = xxh64(&buf, acc);
    run_suite_tail(stage + 1, next_acc)
}

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    run_suite_tail(0, 0x75E1714A16000001)
}
