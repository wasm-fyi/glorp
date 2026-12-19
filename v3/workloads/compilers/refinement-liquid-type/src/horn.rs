use alloc::vec::Vec;
use crate::fourier_motzkin::{check_entails, LinIneq};
use crate::ir::{ArithExpr, BranchCond, CmpOp, KernelIR, Stmt};

#[derive(Clone, Debug)]
pub struct Qualifier {
    pub ineq: LinIneq,
    pub var: usize,
}

#[derive(Clone, Debug)]
pub struct HornConstraint {
    pub hyps: Vec<LinIneq>,
    pub body_kappas: Vec<usize>,
    pub head_kappa: Option<usize>, // Some(k) => infer kappa_k; None => safety check!
    pub safety_goal: Option<LinIneq>,
}

pub struct LiquidResult {
    pub safe: bool,
    pub horn_clauses: u32,
    pub fm_queries: u32,
    pub weakened_quals: u32,
    pub surviving_quals: u32,
    pub safety_checks_passed: u32,
    pub safety_checks_failed: u32,
    pub gc_records: Vec<[i32; 6]>,
}

fn cond_to_ineqs(nvars: usize, c: &BranchCond, negate: bool) -> Vec<LinIneq> {
    let op = if negate {
        match c.op {
            CmpOp::Lt => CmpOp::Ge,
            CmpOp::Le => CmpOp::Gt,
            CmpOp::Eq => return Vec::new(), // != is disjunctive; skip strengthening
            CmpOp::Ge => CmpOp::Lt,
            CmpOp::Gt => CmpOp::Le,
        }
    } else {
        c.op
    };

    let mut out = Vec::new();
    match (op, c.rhs_var) {
        (CmpOp::Lt, Some(rv)) => {
            // lhs <= rv - 1 => lhs - rv + 1 <= 0
            out.push(LinIneq::from_le(nvars, &[(c.lhs, 1), (rv, -1)], 1 - c.rhs_const));
        }
        (CmpOp::Le, Some(rv)) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, 1), (rv, -1)], -c.rhs_const));
        }
        (CmpOp::Gt, Some(rv)) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, -1), (rv, 1)], c.rhs_const + 1));
        }
        (CmpOp::Ge, Some(rv)) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, -1), (rv, 1)], c.rhs_const));
        }
        (CmpOp::Eq, Some(rv)) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, 1), (rv, -1)], -c.rhs_const));
            out.push(LinIneq::from_le(nvars, &[(c.lhs, -1), (rv, 1)], c.rhs_const));
        }
        (CmpOp::Lt, None) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, 1)], 1 - c.rhs_const));
        }
        (CmpOp::Le, None) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, 1)], -c.rhs_const));
        }
        (CmpOp::Gt, None) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, -1)], c.rhs_const + 1));
        }
        (CmpOp::Ge, None) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, -1)], c.rhs_const));
        }
        (CmpOp::Eq, None) => {
            out.push(LinIneq::from_le(nvars, &[(c.lhs, 1)], -c.rhs_const));
            out.push(LinIneq::from_le(nvars, &[(c.lhs, -1)], c.rhs_const));
        }
    }
    out
}

fn arith_to_ineqs(nvars: usize, dst: usize, expr: &ArithExpr) -> Vec<LinIneq> {
    match *expr {
        ArithExpr::Var(v) => alloc::vec![
            LinIneq::from_le(nvars, &[(dst, 1), (v, -1)], 0),
            LinIneq::from_le(nvars, &[(dst, -1), (v, 1)], 0),
        ],
        ArithExpr::Const(k) => alloc::vec![
            LinIneq::from_le(nvars, &[(dst, 1)], -k),
            LinIneq::from_le(nvars, &[(dst, -1)], k),
        ],
        ArithExpr::Add(v, k) => alloc::vec![
            LinIneq::from_le(nvars, &[(dst, 1), (v, -1)], -k),
            LinIneq::from_le(nvars, &[(dst, -1), (v, 1)], k),
        ],
        ArithExpr::AddVars(a, b) => alloc::vec![
            LinIneq::from_le(nvars, &[(dst, 1), (a, -1), (b, -1)], 0),
            LinIneq::from_le(nvars, &[(dst, -1), (a, 1), (b, 1)], 0),
        ],
        ArithExpr::Sub(a, b) => alloc::vec![
            LinIneq::from_le(nvars, &[(dst, 1), (a, -1), (b, 1)], 0),
            LinIneq::from_le(nvars, &[(dst, -1), (a, 1), (b, -1)], 0),
        ],
        ArithExpr::Half(v) => alloc::vec![
            // 0 <= dst and 2*dst <= v and (if v >= 1 => dst < v) => 2*dst - v <= 0, -dst <= 0
            LinIneq::from_le(nvars, &[(dst, -1)], 0),
            LinIneq::from_le(nvars, &[(dst, 2), (v, -1)], 0),
        ],
    }
}

fn generate_qualifiers(nvars: usize) -> Vec<Qualifier> {
    let mut quals = Vec::new();
    for v in 0..nvars {
        // v >= 0  (-v <= 0)
        quals.push(Qualifier { var: v, ineq: LinIneq::from_le(nvars, &[(v, -1)], 0) });
        // v >= 1  (-v + 1 <= 0)
        quals.push(Qualifier { var: v, ineq: LinIneq::from_le(nvars, &[(v, -1)], 1) });
        for u in 0..nvars {
            if u == v {
                continue;
            }
            // v < u  (v - u + 1 <= 0)
            quals.push(Qualifier { var: v, ineq: LinIneq::from_le(nvars, &[(v, 1), (u, -1)], 1) });
            // v <= u (v - u <= 0)
            quals.push(Qualifier { var: v, ineq: LinIneq::from_le(nvars, &[(v, 1), (u, -1)], 0) });
        }
    }
    quals
}

fn gen_constraints(
    nvars: usize,
    stmts: &[Stmt],
    ctx_hyps: &mut Vec<LinIneq>,
    ctx_kappas: &mut Vec<usize>,
    constraints: &mut Vec<HornConstraint>,
) {
    for st in stmts {
        match st {
            Stmt::Let { var, expr, kappa } => {
                let added = arith_to_ineqs(nvars, *var, expr);
                let saved_h = ctx_hyps.len();
                ctx_hyps.extend(added);
                if let Some(k) = kappa {
                    constraints.push(HornConstraint {
                        hyps: ctx_hyps.clone(),
                        body_kappas: ctx_kappas.clone(),
                        head_kappa: Some(*k),
                        safety_goal: None,
                    });
                    ctx_kappas.push(*k);
                }
                let _ = saved_h;
            }
            Stmt::ArrayAccess { idx_var, len_var, .. } => {
                // 0 <= idx_var  (-idx <= 0)
                constraints.push(HornConstraint {
                    hyps: ctx_hyps.clone(),
                    body_kappas: ctx_kappas.clone(),
                    head_kappa: None,
                    safety_goal: Some(LinIneq::from_le(nvars, &[(*idx_var, -1)], 0)),
                });
                // idx_var < len_var  (idx - len + 1 <= 0)
                constraints.push(HornConstraint {
                    hyps: ctx_hyps.clone(),
                    body_kappas: ctx_kappas.clone(),
                    head_kappa: None,
                    safety_goal: Some(LinIneq::from_le(nvars, &[(*idx_var, 1), (*len_var, -1)], 1)),
                });
            }
            Stmt::SliceCheck { lo_var, hi_var, len_var } => {
                constraints.push(HornConstraint {
                    hyps: ctx_hyps.clone(),
                    body_kappas: ctx_kappas.clone(),
                    head_kappa: None,
                    safety_goal: Some(LinIneq::from_le(nvars, &[(*lo_var, -1)], 0)),
                });
                constraints.push(HornConstraint {
                    hyps: ctx_hyps.clone(),
                    body_kappas: ctx_kappas.clone(),
                    head_kappa: None,
                    safety_goal: Some(LinIneq::from_le(nvars, &[(*lo_var, 1), (*hi_var, -1)], 0)),
                });
                constraints.push(HornConstraint {
                    hyps: ctx_hyps.clone(),
                    body_kappas: ctx_kappas.clone(),
                    head_kappa: None,
                    safety_goal: Some(LinIneq::from_le(nvars, &[(*hi_var, 1), (*len_var, -1)], 0)),
                });
            }
            Stmt::If { cond, then_branch, else_branch } => {
                let h_len = ctx_hyps.len();
                let k_len = ctx_kappas.len();
                ctx_hyps.extend(cond_to_ineqs(nvars, cond, false));
                gen_constraints(nvars, then_branch, ctx_hyps, ctx_kappas, constraints);
                ctx_hyps.truncate(h_len);
                ctx_kappas.truncate(k_len);

                ctx_hyps.extend(cond_to_ineqs(nvars, cond, true));
                gen_constraints(nvars, else_branch, ctx_hyps, ctx_kappas, constraints);
                ctx_hyps.truncate(h_len);
                ctx_kappas.truncate(k_len);
            }
            Stmt::ForLoop { idx_var, lo_var, hi_var, inv_kappa, body } => {
                // Loop invariant induction: lo <= idx < hi
                let h_len = ctx_hyps.len();
                let k_len = ctx_kappas.len();
                ctx_hyps.push(LinIneq::from_le(nvars, &[(*lo_var, 1), (*idx_var, -1)], 0));
                ctx_hyps.push(LinIneq::from_le(nvars, &[(*idx_var, 1), (*hi_var, -1)], 1));
                constraints.push(HornConstraint {
                    hyps: ctx_hyps.clone(),
                    body_kappas: ctx_kappas.clone(),
                    head_kappa: Some(*inv_kappa),
                    safety_goal: None,
                });
                ctx_kappas.push(*inv_kappa);
                gen_constraints(nvars, body, ctx_hyps, ctx_kappas, constraints);
                ctx_hyps.truncate(h_len);
                ctx_kappas.truncate(k_len);
            }
        }
    }
}

pub fn solve_liquid_types(kernel: &KernelIR) -> LiquidResult {
    let quals = generate_qualifiers(kernel.nvars);
    let mut ctx_hyps = Vec::new();
    for pc in &kernel.preconds {
        ctx_hyps.extend(cond_to_ineqs(kernel.nvars, pc, false));
    }
    let mut ctx_kappas = Vec::new();
    let mut constraints = Vec::new();
    gen_constraints(kernel.nvars, &kernel.body, &mut ctx_hyps, &mut ctx_kappas, &mut constraints);

    // Houdini assignment: k_sol[k][q_idx] = true initially for every qualifier
    let mut k_sol: Vec<Vec<bool>> = (0..kernel.nkappas)
        .map(|_| alloc::vec![true; quals.len()])
        .collect();

    let mut fm_queries: u32 = 0;
    let mut weakened_quals: u32 = 0;

    let mut full_hyps: Vec<LinIneq> = Vec::with_capacity(64);

    // Fixpoint weakening loop over Horn clauses with kappa heads
    loop {
        let mut changed = false;
        for hc in &constraints {
            let Some(head_k) = hc.head_kappa else {
                continue;
            };
            full_hyps.clear();
            full_hyps.extend_from_slice(&hc.hyps);
            for &bk in &hc.body_kappas {
                if bk == head_k {
                    continue;
                }
                for (qi, &active) in k_sol[bk].iter().enumerate() {
                    if active {
                        full_hyps.push(quals[qi].ineq.clone());
                    }
                }
            }
            for (qi, q) in quals.iter().enumerate() {
                if !k_sol[head_k][qi] {
                    continue;
                }
                fm_queries += 1;
                if !check_entails(&full_hyps, &q.ineq) {
                    k_sol[head_k][qi] = false;
                    weakened_quals += 1;
                    changed = true;
                }
            }
        }
        if !changed {
            break;
        }
    }

    // Check all safety assertions against solved liquid types
    let mut passed: u32 = 0;
    let mut failed: u32 = 0;
    for hc in &constraints {
        let Some(ref goal) = hc.safety_goal else {
            continue;
        };
        full_hyps.clear();
        full_hyps.extend_from_slice(&hc.hyps);
        for &bk in &hc.body_kappas {
            for (qi, &active) in k_sol[bk].iter().enumerate() {
                if active {
                    full_hyps.push(quals[qi].ineq.clone());
                }
            }
        }
        fm_queries += 1;
        if check_entails(&full_hyps, goal) {
            passed += 1;
        } else {
            failed += 1;
        }
    }

    let mut surviving: u32 = 0;
    let mut gc_records: Vec<[i32; 6]> = Vec::new();
    for (k, sol) in k_sol.iter().enumerate() {
        for (qi, &active) in sol.iter().enumerate() {
            if active {
                surviving += 1;
                if gc_records.len() < 32 {
                    let ineq = &quals[qi].ineq;
                    // Find first two non-zero coeffs for WasmGC pred_le evaluation
                    let mut slots: [(i32, i32); 2] = [(0, 0), (0, 0)];
                    let mut si = 0;
                    for (vi, &c) in ineq.coeffs.iter().enumerate() {
                        if c != 0 && si < 2 {
                            slots[si] = (c as i32, vi as i32);
                            si += 1;
                        }
                    }
                    gc_records.push([
                        slots[0].0,
                        slots[0].1,
                        slots[1].0,
                        slots[1].1,
                        ineq.constant as i32,
                        k as i32,
                    ]);
                }
            }
        }
    }

    LiquidResult {
        safe: failed == 0,
        horn_clauses: constraints.len() as u32,
        fm_queries,
        weakened_quals,
        surviving_quals: surviving,
        safety_checks_passed: passed,
        safety_checks_failed: failed,
        gc_records,
    }
}
