use alloc::vec;
use alloc::vec::Vec;
use libm::{fabs, sqrt};
use smallvec::SmallVec;

use crate::csr::CsrBiGraph;

pub struct HitsResult {
    pub hub: Vec<f64>,
    pub auth: Vec<f64>,
    pub iters: usize,
    pub sigma_auth: f64,
    pub sigma_hub: f64,
    pub eigen_residual: f64,
    pub top_hubs: SmallVec<[u32; 8]>,
    pub top_auths: SmallVec<[u32; 8]>,
}

#[inline]
fn spmv(row: &[usize], col: &[u32], val: &[f64], x: &[f64], y: &mut [f64]) {
    let n = y.len();
    for i in 0..n {
        let mut sum = 0.0f64;
        let start = row[i];
        let end = row[i + 1];
        for idx in start..end {
            sum += val[idx] * x[col[idx] as usize];
        }
        y[i] = sum;
    }
}

#[inline]
fn normalize_l2(v: &mut [f64]) -> f64 {
    let mut sq = 0.0f64;
    for &x in v.iter() {
        sq += x * x;
    }
    let norm = sqrt(sq);
    if norm > 0.0 {
        let inv = 1.0 / norm;
        for x in v.iter_mut() {
            *x *= inv;
        }
    }
    norm
}

#[inline]
fn l2_diff(a: &[f64], b: &[f64]) -> f64 {
    let mut sq = 0.0f64;
    for i in 0..a.len() {
        let d = a[i] - b[i];
        sq += d * d;
    }
    sqrt(sq)
}

fn top_k_indices(scores: &[f64], k: usize) -> SmallVec<[u32; 8]> {
    let mut idx: Vec<u32> = (0..scores.len() as u32).collect();
    idx.sort_unstable_by(|&a, &b| {
        let sa = scores[a as usize];
        let sb = scores[b as usize];
        sb.partial_cmp(&sa)
            .unwrap_or(core::cmp::Ordering::Equal)
            .then_with(|| a.cmp(&b))
    });
    let mut out = SmallVec::new();
    for &id in idx.iter().take(k) {
        out.push(id);
    }
    out
}

pub fn solve_hits(g: &CsrBiGraph, max_iters: usize, tol: f64) -> HitsResult {
    let n = g.n;
    let init = 1.0 / sqrt(n as f64);
    let mut hub = vec![init; n];
    let mut auth = vec![init; n];
    let mut next_auth = vec![0.0f64; n];
    let mut next_hub = vec![0.0f64; n];

    let mut iters = 0usize;
    let mut sigma_auth = 0.0f64;
    let mut sigma_hub = 0.0f64;

    for it in 1..=max_iters {
        iters = it;
        // Authority step: a_{t} = normalize(A^T * h_{t-1})
        spmv(&g.tr_row, &g.tr_col, &g.tr_val, &hub, &mut next_auth);
        sigma_auth = normalize_l2(&mut next_auth);

        // Hub step: h_{t} = normalize(A * a_{t})
        spmv(&g.fwd_row, &g.fwd_col, &g.fwd_val, &next_auth, &mut next_hub);
        sigma_hub = normalize_l2(&mut next_hub);

        let da = l2_diff(&auth, &next_auth);
        let dh = l2_diff(&hub, &next_hub);

        auth.copy_from_slice(&next_auth);
        hub.copy_from_slice(&next_hub);

        if da < tol && dh < tol {
            break;
        }
    }

    // Verify dominant singular-pair residual: || A^T (A * a) - sigma^2 * a ||_2
    let mut tmp = vec![0.0f64; n];
    let mut ata_a = vec![0.0f64; n];
    spmv(&g.fwd_row, &g.fwd_col, &g.fwd_val, &auth, &mut tmp);
    spmv(&g.tr_row, &g.tr_col, &g.tr_val, &tmp, &mut ata_a);

    let mut rayleigh = 0.0f64;
    for i in 0..n {
        rayleigh += auth[i] * ata_a[i];
    }
    let mut res_sq = 0.0f64;
    for i in 0..n {
        let d = ata_a[i] - rayleigh * auth[i];
        res_sq += d * d;
    }
    let eigen_residual = sqrt(res_sq);

    let sigma_diff = fabs(sigma_auth - sigma_hub);
    let _ = sigma_diff;

    let top_hubs = top_k_indices(&hub, 8);
    let top_auths = top_k_indices(&auth, 8);

    HitsResult {
        hub,
        auth,
        iters,
        sigma_auth,
        sigma_hub,
        eigen_residual,
        top_hubs,
        top_auths,
    }
}
