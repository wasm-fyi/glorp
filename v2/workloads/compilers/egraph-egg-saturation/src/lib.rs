//! Equality Saturation (`egg`-style e-graph) term rewriter and DP extractor.
//! Pure Wasm 2.0 core workload (`imports: "none"`, idempotent, deterministic).

#![allow(dead_code)]

mod egraph;
mod ematch;
mod extract;
mod lang;
mod rules;
mod union_find;

use egraph::EGraph;
use ematch::Rewrite;
use extract::{AstSize, CostFunction, CycleCost, Extractor};
use lang::parse_sexpr;
use rules::build_rules;
use union_find::Id;
use xxhash_rust::xxh3::xxh3_64;

struct SatReport {
    iterations: u32,
    saturated: bool,
    final_classes: u32,
    final_nodes: u32,
    total_unions: u64,
}

/// Runs equality saturation with egg-style exponential backoff scheduler and node budget.
fn saturate(
    egraph: &mut EGraph,
    rules: &mut [Rewrite],
    max_iters: usize,
    node_limit: usize,
) -> SatReport {
    // Reset backoff state for each problem
    for r in rules.iter_mut() {
        r.match_limit = 256;
        r.ban_until = 0;
        r.ban_length = 1;
    }

    let mut iterations = 0u32;
    let mut saturated = false;

    for iter in 0..max_iters {
        iterations = (iter + 1) as u32;
        if egraph.total_size() >= node_limit {
            break;
        }

        let class_ids = egraph.sorted_class_ids();

        // Read-phase: e-match all active (non-banned) rules on the frozen e-graph.
        let mut all_matches: Vec<(usize, Vec<(Id, ematch::Subst)>)> = Vec::new();
        let mut any_banned = false;
        for (ri, rule) in rules.iter_mut().enumerate() {
            if iter < rule.ban_until {
                any_banned = true;
                continue;
            }
            let cap = rule.match_limit + 1;
            let matches = rule.search(egraph, &class_ids, cap);
            if matches.len() > rule.match_limit {
                // Exponential backoff like egg's BackoffScheduler
                rule.ban_until = iter + rule.ban_length;
                rule.ban_length = (rule.ban_length * 2).min(8);
                rule.match_limit = (rule.match_limit * 2).min(2048);
                any_banned = true;
                continue;
            }
            if !matches.is_empty() {
                all_matches.push((ri, matches));
            }
        }

        // Write-phase: apply matched rules via dynamic `Applier` trait dispatch.
        let prev_unions = egraph.total_unions;
        let prev_size = egraph.total_size();
        for (ri, matches) in all_matches {
            let applier: &dyn ematch::Applier = &*rules[ri].applier;
            for (cid, subst) in &matches {
                if egraph.total_size() >= node_limit {
                    break;
                }
                applier.apply_one(egraph, *cid, subst);
            }
        }

        // Upward congruence-closure & abstract domain fixpoint rebuild.
        egraph.rebuild();

        let grew = egraph.total_unions != prev_unions || egraph.total_size() != prev_size;
        if !grew && !any_banned {
            saturated = true;
            break;
        }
    }

    SatReport {
        iterations,
        saturated,
        final_classes: egraph.number_of_classes() as u32,
        final_nodes: egraph.total_size() as u32,
        total_unions: egraph.total_unions,
    }
}

/// Real-world algebraic, strength-reduction, compiler IR, and Hacker's Delight expressions.
const BENCHMARK_EXPRS: &[&str] = &[
    // 1. Strength reduction + distributive factoring + constant folding
    "(+ (* x 16) (+ (* y 16) (* (- x x) 999)))",
    // 2. Hacker's Delight: ((x ^ y) + ((x & y) << 1)) - y == x
    "(- (+ (^ x y) (<< (& x y) 1)) y)",
    // 3. De Morgan + double negation + absorption: ~((~x) | (~(x | y))) == x
    "(~ (| (~ x) (~ (| x y))))",
    // 4. Power-of-2 division & modulo strength reduction + redundant mask via known-bits
    "(+ (& (/ x 8) 0x1fffffff) (% y 64))",
    // 5. Rotate-left recognition from shift-or pair + redundant XOR cancel
    "(^ (| (<< x 7) (>> x 25)) (^ z z))",
    // 6. Hacker's Delight: -(~x) + ~(-y) == x + y
    "(+ (neg (~ x)) (~ (neg y)))",
    // 7. Branchless bit-mux simplification + masked identity
    "(| (& (^ x 0) m) (& (& y 0xffffffff) (~ m)))",
    // 8. Complex polynomial / affine address calculation with cancellation
    "(- (+ (* a (+ b c)) (* a (- d c))) (* a (+ b d)))",
    // 9. Nested shift merging + power-of-two multiply chain
    "(<< (* (<< x 3) 4) 2)",
    // 10. Select & min/max folding with constant-folded predicate
    "(select (== (+ x 0) (- (+ x y) y)) (minu a (| a (& a b))) (maxu c 0))",
    // 11. Hacker's Delight: ((a | b) - (a & b)) ^ ((a | b) + (a & b) - a - b)
    "(^ (- (| a b) (& a b)) (- (+ (| a b) (& a b)) (+ a b)))",
    // 12. Multi-variable bit-twiddling & strength reduction pipeline
    "(+ (* (+ (>> x 2) (>> x 2)) 8) (& (% (+ y 0) 32) 0x000000ff))",
];

/// Deterministic concrete test environments used to verify semantic preservation of extracted ASTs.
const TEST_ENVS: &[[u32; 10]] = &[
    [0x12345678, 0x9abcdef0, 0x0f0f0f0f, 0xdeadbeef, 17, 42, 99, 7, 13, 0x00ff00ff],
    [0xffffffff, 0x00000001, 0x80000000, 0x7fffffff, 255, 1024, 3, 5, 11, 0xf0f0f0f0],
    [0x00000000, 0x55555555, 0xaaaaaaaa, 0x31415926, 65535, 12345, 77, 19, 31, 0x13579bdf],
];

#[no_mangle]
pub extern "C" fn benchmark() -> u64 {
    let mut rules = build_rules();
    let cost_models: [&dyn CostFunction; 2] = [&AstSize, &CycleCost];

    let mut digest_buf: Vec<u8> = Vec::with_capacity(8192);
    let mut verified_evals: u64 = 0;

    // Run each expression through independent saturation + dual-cost DP extraction + equivalence check
    for (idx, &src) in BENCHMARK_EXPRS.iter().enumerate() {
        let orig = parse_sexpr(src);
        let mut eg = EGraph::new();
        let root = eg.add_expr(&orig);
        eg.rebuild();

        let report = saturate(&mut eg, &mut rules, 9, 1800);

        digest_buf.extend_from_slice(&(idx as u32).to_le_bytes());
        digest_buf.extend_from_slice(&report.iterations.to_le_bytes());
        digest_buf.push(u8::from(report.saturated));
        digest_buf.extend_from_slice(&report.final_classes.to_le_bytes());
        digest_buf.extend_from_slice(&report.final_nodes.to_le_bytes());
        digest_buf.extend_from_slice(&report.total_unions.to_le_bytes());

        for (cm_idx, &cf) in cost_models.iter().enumerate() {
            let ext = Extractor::new(&eg, cf);
            let (best_cost, extracted) = ext.find_best(root);

            digest_buf.push(cm_idx as u8);
            digest_buf.extend_from_slice(&best_cost.to_le_bytes());
            extracted.encode_bytes(&mut digest_buf);

            // Verify semantic equivalence on all concrete environments!
            for env in TEST_ENVS {
                let v_orig = orig.eval(env).unwrap_or(0);
                let v_ext = extracted.eval(env).unwrap_or(0);
                if v_orig != v_ext {
                    // Soundness bug would trigger a distinct sentinel / trap
                    core::arch::wasm32::unreachable();
                }
                verified_evals = verified_evals
                    .wrapping_mul(6364136223846793005)
                    .wrapping_add(v_ext as u64 ^ 0x9e3779b97f4a7c15);
            }
        }
    }

    // Joint multi-expression e-graph: insert related expressions together to exercise
    // cross-expression sharing & congruence closure across a shared DAG!
    {
        let mut joint = EGraph::new();
        let mut roots = Vec::with_capacity(BENCHMARK_EXPRS.len());
        let mut origs = Vec::with_capacity(BENCHMARK_EXPRS.len());
        for &src in &BENCHMARK_EXPRS[..8] {
            let e = parse_sexpr(src);
            roots.push(joint.add_expr(&e));
            origs.push(e);
        }
        joint.rebuild();
        let rep = saturate(&mut joint, &mut rules, 7, 2600);
        digest_buf.extend_from_slice(&rep.final_classes.to_le_bytes());
        digest_buf.extend_from_slice(&rep.final_nodes.to_le_bytes());
        digest_buf.extend_from_slice(&rep.total_unions.to_le_bytes());

        let ext = Extractor::new(&joint, &CycleCost);
        for (i, &r) in roots.iter().enumerate() {
            let (c, best) = ext.find_best(r);
            digest_buf.extend_from_slice(&c.to_le_bytes());
            best.encode_bytes(&mut digest_buf);
            let v1 = origs[i].eval(&TEST_ENVS[0]).unwrap_or(0);
            let v2 = best.eval(&TEST_ENVS[0]).unwrap_or(0);
            if v1 != v2 {
                core::arch::wasm32::unreachable();
            }
            verified_evals ^= (v2 as u64).rotate_left((i * 7) as u32);
        }
    }

    digest_buf.extend_from_slice(&verified_evals.to_le_bytes());
    xxh3_64(&digest_buf)
}
