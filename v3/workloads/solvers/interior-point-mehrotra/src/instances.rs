//! Deterministic real-world structured LP benchmark generators (zero host imports).
//!
//! All generated Linear Programs are guaranteed strictly primal-dual feasible and bounded
//! with full row-rank constraint matrices `A`, realistic sparsity structure, and known
//! interior points so Mehrotra's IPM converges cleanly to machine-level duality gap.

use rand_chacha::rand_core::{RngCore, SeedableRng};
use rand_chacha::ChaCha8Rng;

use crate::mehrotra::LpProblem;
use crate::sparse::SparseMatrix;

fn rand_f64(rng: &mut ChaCha8Rng, lo: f64, hi: f64) -> f64 {
    let u = (rng.next_u64() >> 11) as f64 / ((1u64 << 53) as f64);
    lo + u * (hi - lo)
}

/// 1. Multi-Period Production Planning & Resource Allocation LP:
///    Minimize production + inventory holding costs subject to machine-hour resource limits
///    and multi-period inventory balance equations (`I_{t-1} + P_t - I_t = D_t`).
pub fn gen_production_planning_lp(
    num_products: usize,
    num_periods: usize,
    num_resources: usize,
    seed: u64,
) -> LpProblem {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    // Variables per (product, period): production P_{p,t} >= 0, inventory I_{p,t} >= 0
    // Plus slack variables S_{r,t} >= 0 for each resource capacity constraint
    let n_prod = num_products * num_periods;
    let n_inv = num_products * num_periods;
    let n_slack = num_resources * num_periods;
    let n = n_prod + n_inv + n_slack;

    // Constraints:
    //   [0 .. n_prod): inventory balance  P_{p,t} + I_{p,t-1} - I_{p,t} = demand_{p,t}
    //   [n_prod .. n_prod + n_slack): resource limits  sum_p usage_{r,p} * P_{p,t} + S_{r,t} = cap_{r,t}
    let m = n_prod + n_slack;
    let mut triplets = Vec::with_capacity(n * 4);
    let mut b = vec![0.0_f64; m];
    let mut c = vec![0.0_f64; n];

    let p_var = |p: usize, t: usize| p * num_periods + t;
    let i_var = |p: usize, t: usize| n_prod + p * num_periods + t;
    let s_var = |r: usize, t: usize| n_prod + n_inv + r * num_periods + t;

    // Generate demands & costs
    let mut demands = vec![0.0_f64; n_prod];
    for p in 0..num_products {
        let base_cost = rand_f64(&mut rng, 4.0, 18.0);
        let hold_cost = rand_f64(&mut rng, 0.5, 2.5);
        for t in 0..num_periods {
            let seasonal = 1.0 + 0.35 * ((t as f64) * 1.1).sin();
            let d = rand_f64(&mut rng, 5.0, 15.0) * seasonal;
            demands[p_var(p, t)] = d;
            c[p_var(p, t)] = base_cost * (1.0 + 0.15 * ((t + p) % 3) as f64);
            c[i_var(p, t)] = hold_cost;

            let row = p_var(p, t);
            b[row] = d;
            triplets.push((row, p_var(p, t), 1.0));
            triplets.push((row, i_var(p, t), -1.0));
            if t > 0 {
                triplets.push((row, i_var(p, t - 1), 1.0));
            }
        }
    }

    // Sparse resource usage matrix (each product uses 3 resources)
    for r in 0..num_resources {
        let mut res_prods = Vec::new();
        for p in 0..num_products {
            if (p + r) % 2 == 0 || (p * 3 + r) % 5 == 0 {
                let u = rand_f64(&mut rng, 0.5, 2.2);
                res_prods.push((p, u));
            }
        }
        if res_prods.is_empty() {
            res_prods.push((r % num_products, 1.0));
        }

        for t in 0..num_periods {
            let row = n_prod + r * num_periods + t;
            let mut needed = 0.0;
            for &(p, u) in &res_prods {
                triplets.push((row, p_var(p, t), u));
                needed += u * demands[p_var(p, t)];
            }
            // Add slack variable so capacity constraint is always feasible with headroom
            triplets.push((row, s_var(r, t), 1.0));
            c[s_var(r, t)] = 0.01;
            b[row] = needed * rand_f64(&mut rng, 1.25, 1.55) + 5.0;
        }
    }

    LpProblem {
        a: SparseMatrix::from_triplets(m, n, &triplets),
        b,
        c,
    }
}

/// 2. Capacitated Sparse Transportation / Logistics Network LP:
///    Route goods from `nsrc` warehouses to `ndst` regional depots over sparse shipping lanes
///    with per-lane upper capacities (`x_e + s_e = cap_e`) and demand fulfillment.
pub fn gen_transportation_lp(nsrc: usize, ndst: usize, seed: u64) -> LpProblem {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);

    // Build sparse bipartite lanes (~40% density + guaranteed spanning coverage)
    let mut lanes: Vec<(usize, usize, f64, f64)> = Vec::new();
    for s in 0..nsrc {
        for d in 0..ndst {
            let guaranteed = (d % nsrc == s) || ((d + 1) % nsrc == s) || ((d + 3) % nsrc == s);
            if guaranteed || (rng.next_u64() % 100) < 35 {
                let cost = rand_f64(&mut rng, 1.5, 25.0);
                let cap = rand_f64(&mut rng, 18.0, 42.0);
                lanes.push((s, d, cost, cap));
            }
        }
    }

    let n_lanes = lanes.len();
    // Variables: flow f_e >= 0 (n_lanes), capacity slack u_e >= 0 (n_lanes), supply slack w_s >= 0 (nsrc)
    let n = 2 * n_lanes + nsrc;
    // Constraints:
    //   [0..nsrc): supply  sum_{e from s} f_e + w_s = supply_s
    //   [nsrc..nsrc+ndst): demand  sum_{e to d} f_e = demand_d
    //   [nsrc+ndst..): lane capacities  f_e + u_e = cap_e
    let m = nsrc + ndst + n_lanes;

    // Construct strictly feasible interior flow `f_init` first so b is guaranteed interior-feasible
    let mut supply = vec![0.0_f64; nsrc];
    let mut demand = vec![0.0_f64; ndst];
    let mut triplets = Vec::with_capacity(n_lanes * 4 + nsrc);
    let mut c = vec![0.0_f64; n];
    let mut b = vec![0.0_f64; m];

    for (e, &(s, d, cost, cap)) in lanes.iter().enumerate() {
        let f_int = cap * rand_f64(&mut rng, 0.25, 0.55);
        supply[s] += f_int;
        demand[d] += f_int;

        c[e] = cost;
        c[n_lanes + e] = 0.0;

        triplets.push((s, e, 1.0));
        triplets.push((nsrc + d, e, 1.0));
        triplets.push((nsrc + ndst + e, e, 1.0));
        triplets.push((nsrc + ndst + e, n_lanes + e, 1.0));
        b[nsrc + ndst + e] = cap;
    }

    for s in 0..nsrc {
        let w_var = 2 * n_lanes + s;
        triplets.push((s, w_var, 1.0));
        c[w_var] = 0.05;
        b[s] = supply[s] * 1.35 + 4.0;
    }
    for d in 0..ndst {
        b[nsrc + d] = demand[d];
    }

    LpProblem {
        a: SparseMatrix::from_triplets(m, n, &triplets),
        b,
        c,
    }
}

/// 3. Sparse L1-Regression / Basis Pursuit Denoising LP:
///    minimize sum_i (e^+_i + e^-_i) + lambda * sum_j (w^+_j + w^-_j)
///    subject to  H (w^+ - w^-) + (e^+ - e^-) = y_obs,  w^+, w^-, e^+, e^- >= 0.
pub fn gen_l1_regression_lp(m_obs: usize, p_feat: usize, seed: u64) -> LpProblem {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    // Variables: w+ (p), w- (p), e+ (m), e- (m)
    let n = 2 * p_feat + 2 * m_obs;
    let m = m_obs;

    let mut triplets = Vec::with_capacity(m_obs * 8);
    let mut c = vec![0.0_f64; n];
    let mut b = vec![0.0_f64; m];

    // Sparse ground-truth signal
    let mut w_true = vec![0.0_f64; p_feat];
    for j in 0..p_feat {
        if j % 4 == 0 {
            w_true[j] = rand_f64(&mut rng, -3.5, 3.5);
        }
    }

    let lambda = 0.25;
    for j in 0..p_feat {
        c[j] = lambda;
        c[p_feat + j] = lambda;
    }
    for i in 0..m_obs {
        c[2 * p_feat + i] = 1.0;
        c[2 * p_feat + m_obs + i] = 1.0;
    }

    // Sparse banded + random observation matrix H (5 nonzeros per row)
    for i in 0..m_obs {
        let mut y_val = 0.0;
        let center = (i * p_feat) / m_obs;
        for off in 0..5 {
            let j = (center + off * 3) % p_feat;
            let hij = rand_f64(&mut rng, -1.5, 1.5);
            let hij = if hij.abs() < 0.2 { 0.7 } else { hij };
            triplets.push((i, j, hij));
            triplets.push((i, p_feat + j, -hij));
            y_val += hij * w_true[j];
        }
        // Residual variables e+_i - e-_i
        triplets.push((i, 2 * p_feat + i, 1.0));
        triplets.push((i, 2 * p_feat + m_obs + i, -1.0));
        // Add sparse outlier noise
        let noise = if i % 7 == 0 {
            rand_f64(&mut rng, -2.5, 2.5)
        } else {
            rand_f64(&mut rng, -0.15, 0.15)
        };
        b[i] = y_val + noise;
    }

    LpProblem {
        a: SparseMatrix::from_triplets(m, n, &triplets),
        b,
        c,
    }
}

/// 4. Minimum-Cost Directed Mesh Network Flow LP (with flow conservation & arc capacities):
///    Routes multi-source supply to sinks across an `R x C` directed grid with diagonal links.
pub fn gen_mesh_network_flow_lp(rows: usize, cols: usize, seed: u64) -> LpProblem {
    let mut rng = ChaCha8Rng::seed_from_u64(seed);
    let nv = rows * cols;
    let mut edges: Vec<(usize, usize, f64, f64)> = Vec::new();

    for r in 0..rows {
        for col in 0..cols {
            let u = r * cols + col;
            if col + 1 < cols {
                let v = r * cols + (col + 1);
                edges.push((u, v, rand_f64(&mut rng, 1.0, 12.0), rand_f64(&mut rng, 15.0, 35.0)));
            }
            if r + 1 < rows {
                let v = (r + 1) * cols + col;
                edges.push((u, v, rand_f64(&mut rng, 1.0, 12.0), rand_f64(&mut rng, 15.0, 35.0)));
            }
            if r + 1 < rows && col + 1 < cols {
                let v = (r + 1) * cols + (col + 1);
                edges.push((u, v, rand_f64(&mut rng, 1.5, 14.0), rand_f64(&mut rng, 12.0, 28.0)));
            }
        }
    }

    let ne = edges.len();
    // Drop the last node's redundant flow-conservation row so incidence matrix has full row rank!
    let m_flow = nv - 1;
    let m = m_flow + ne;
    // Variables: arc flow f_e >= 0 (ne), arc capacity slack s_e >= 0 (ne)
    let n = 2 * ne;

    let mut triplets = Vec::with_capacity(ne * 4);
    let mut b = vec![0.0_f64; m];
    let mut c = vec![0.0_f64; n];

    // Construct strictly interior feasible flow f_int so net divergence b is exact
    let mut div = vec![0.0_f64; nv];
    for (e, &(u, v, cost, cap)) in edges.iter().enumerate() {
        let f_int = cap * rand_f64(&mut rng, 0.25, 0.65);
        div[u] += f_int;
        div[v] -= f_int;

        c[e] = cost;
        c[ne + e] = 0.0;

        if u < m_flow {
            triplets.push((u, e, 1.0));
        }
        if v < m_flow {
            triplets.push((v, e, -1.0));
        }
        triplets.push((m_flow + e, e, 1.0));
        triplets.push((m_flow + e, ne + e, 1.0));
        b[m_flow + e] = cap;
    }

    for u in 0..m_flow {
        b[u] = div[u];
    }

    LpProblem {
        a: SparseMatrix::from_triplets(m, n, &triplets),
        b,
        c,
    }
}
