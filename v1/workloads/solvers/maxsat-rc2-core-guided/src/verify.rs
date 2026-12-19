use crate::lit::{Lit, WcnfInstance};
use crate::rc2::Rc2Solution;

#[inline]
fn eval_clause(lits: &[Lit], model: &[bool]) -> bool {
    for &l in lits {
        let v = model[l.var() as usize];
        let sat = if l.is_neg() { !v } else { v };
        if sat {
            return true;
        }
    }
    false
}

/// Independently verify hard-clause feasibility, exact soft-clause cost, and
/// (for small instances) exhaustive 2^n global optimality. Traps on any violation.
pub fn verify_solution(inst: &WcnfInstance, sol: &Rc2Solution) -> u64 {
    if !sol.satisfiable {
        core::arch::wasm32::unreachable();
    }
    if sol.model.len() < inst.num_vars as usize {
        core::arch::wasm32::unreachable();
    }

    // 1. Every hard clause MUST be satisfied
    for hc in &inst.hard_clauses {
        if !eval_clause(hc, &sol.model) {
            core::arch::wasm32::unreachable();
        }
    }

    // 2. Exact soft-clause penalty MUST equal RC2's reported optimal cost
    let mut recomputed = 0u64;
    for sc in &inst.soft_clauses {
        if !eval_clause(&sc.lits, &sol.model) {
            recomputed += sc.weight;
        }
    }
    if recomputed != sol.optimal_cost {
        core::arch::wasm32::unreachable();
    }

    // 3. Exhaustive 2^n global optimality check on small instances
    if inst.check_bruteforce && inst.num_vars <= 14 {
        let mut best = u64::MAX;
        let total = 1u32 << inst.num_vars;
        let mut assign = [false; 14];
        for mask in 0..total {
            for v in 0..(inst.num_vars as usize) {
                assign[v] = ((mask >> v) & 1) != 0;
            }
            let mut hard_ok = true;
            for hc in &inst.hard_clauses {
                if !eval_clause(hc, &assign) {
                    hard_ok = false;
                    break;
                }
            }
            if !hard_ok {
                continue;
            }
            let mut cost = 0u64;
            for sc in &inst.soft_clauses {
                if !eval_clause(&sc.lits, &assign) {
                    cost += sc.weight;
                    if cost >= best {
                        break;
                    }
                }
            }
            if cost < best {
                best = cost;
            }
        }
        if best != sol.optimal_cost {
            core::arch::wasm32::unreachable();
        }
    }

    // Pack model bits into a deterministic digest
    let mut bits = 0u64;
    for (i, &b) in sol.model.iter().enumerate() {
        if b {
            bits ^= 1u64 << (i & 63);
        }
    }
    bits ^ recomputed.wrapping_mul(0x9e37_79b9_7f4a_7c15)
}
