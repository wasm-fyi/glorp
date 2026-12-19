use crate::mesh::{TriMesh, VertexRole};
use glam::DVec3;
use std::collections::HashMap;

#[derive(Clone)]
pub struct SparseCsr {
    pub n: usize,
    pub row_ptr: Vec<usize>,
    pub col_idx: Vec<usize>,
    pub values: Vec<f64>,
}

impl SparseCsr {
    pub fn mul_vec(&self, x: &[f64]) -> Vec<f64> {
        let mut y = vec![0.0; self.n];
        for r in 0..self.n {
            let mut sum = 0.0;
            for idx in self.row_ptr[r]..self.row_ptr[r + 1] {
                sum += self.values[idx] * x[self.col_idx[idx]];
            }
            y[r] = sum;
        }
        y
    }
}

#[allow(dead_code)]
pub struct BiharmonicPartition {
    pub free_vertices: Vec<usize>,
    pub constrained_vertices: Vec<usize>,
    pub vertex_to_free: Vec<Option<usize>>,
    pub vertex_to_constrained: Vec<Option<usize>>,
    pub k_ff: SparseCsr,
    pub k_fc_rows: Vec<Vec<(usize, f64)>>,
    pub mass_inv: Vec<f64>,
}

#[inline]
fn cotangent_angle(a: DVec3, b: DVec3, c: DVec3) -> f64 {
    let u = b - a;
    let v = c - a;
    let denom = u.cross(v).length();
    if denom < 1e-12 {
        return 0.0;
    }
    (u.dot(v) / denom).clamp(-20.0, 20.0)
}

/// Builds the lumped Voronoi/barycentric mass matrix and cotangent stiffness Laplacian L,
/// then assembles the clamped bi-harmonic operator K = L * M^-1 * L and partitions Free vs Constrained DOFs.
pub fn assemble_biharmonic(mesh: &TriMesh) -> BiharmonicPartition {
    let n = mesh.vertex_count();
    let mut area = vec![0.0_f64; n];
    let mut edge_weights: HashMap<(usize, usize), f64> = HashMap::with_capacity(n * 4);

    for &[i, j, k] in &mesh.triangles {
        let pi = mesh.positions[i];
        let pj = mesh.positions[j];
        let pk = mesh.positions[k];

        let tri_area = 0.5 * (pj - pi).cross(pk - pi).length().max(1e-12);
        let third = tri_area / 3.0;
        area[i] += third;
        area[j] += third;
        area[k] += third;

        let cot_i = cotangent_angle(pi, pj, pk);
        let cot_j = cotangent_angle(pj, pk, pi);
        let cot_k = cotangent_angle(pk, pi, pj);

        add_edge_weight(&mut edge_weights, j, k, 0.5 * cot_i);
        add_edge_weight(&mut edge_weights, k, i, 0.5 * cot_j);
        add_edge_weight(&mut edge_weights, i, j, 0.5 * cot_k);
    }

    // Build cotangent Laplacian rows: L_ii = sum_j w_ij, L_ij = -w_ij
    let mut lap_rows: Vec<Vec<(usize, f64)>> = vec![Vec::new(); n];
    let mut diag_l = vec![0.0_f64; n];

    for (&(u, v), &w_raw) in &edge_weights {
        let w = w_raw.max(1e-4);
        diag_l[u] += w;
        diag_l[v] += w;
        lap_rows[u].push((v, -w));
        lap_rows[v].push((u, -w));
    }
    for i in 0..n {
        lap_rows[i].push((i, diag_l[i]));
        lap_rows[i].sort_unstable_by_key(|&(col, _)| col);
    }

    let mass_inv: Vec<f64> = area.iter().map(|&a| 1.0 / a.max(1e-8)).collect();

    // Partition vertices into Free (F) vs Constrained (C)
    let mut free_vertices = Vec::new();
    let mut constrained_vertices = Vec::new();
    let mut vertex_to_free = vec![None; n];
    let mut vertex_to_constrained = vec![None; n];

    for (v, &role) in mesh.roles.iter().enumerate() {
        if role == VertexRole::Free {
            vertex_to_free[v] = Some(free_vertices.len());
            free_vertices.push(v);
        } else {
            vertex_to_constrained[v] = Some(constrained_vertices.len());
            constrained_vertices.push(v);
        }
    }

    let nf = free_vertices.len();

    // Assemble K = L * M^-1 * L directly into K_FF (CSR) and K_FC (row list)
    let mut k_ff_row_ptr = Vec::with_capacity(nf + 1);
    let mut k_ff_col_idx = Vec::with_capacity(nf * 18);
    let mut k_ff_values = Vec::with_capacity(nf * 18);
    let mut k_fc_rows = vec![Vec::new(); nf];

    let mut accum = vec![0.0_f64; n];
    let mut touched = Vec::with_capacity(64);
    let mut mark = vec![0usize; n];
    let mut stamp = 1usize;

    k_ff_row_ptr.push(0);
    for (fi, &vi) in free_vertices.iter().enumerate() {
        stamp += 1;
        touched.clear();

        // Row vi of L * M^-1 * L = sum_m L[vi, m] * M_inv[m] * L[m, :]
        for &(m, l_im) in &lap_rows[vi] {
            let scale = l_im * mass_inv[m];
            for &(col, l_mc) in &lap_rows[m] {
                if mark[col] != stamp {
                    mark[col] = stamp;
                    accum[col] = 0.0;
                    touched.push(col);
                }
                accum[col] += scale * l_mc;
            }
        }

        let mut ff_entries: Vec<(usize, f64)> = Vec::new();
        let mut fc_entries: Vec<(usize, f64)> = Vec::new();
        for &col in &touched {
            let val = accum[col];
            if val.abs() < 1e-14 {
                continue;
            }
            if let Some(fj) = vertex_to_free[col] {
                let reg = if fj == fi { 1e-8 } else { 0.0 };
                ff_entries.push((fj, val + reg));
            } else if let Some(cj) = vertex_to_constrained[col] {
                fc_entries.push((cj, val));
            }
        }

        ff_entries.sort_unstable_by_key(|&(c, _)| c);
        fc_entries.sort_unstable_by_key(|&(c, _)| c);

        for (c, v) in ff_entries {
            k_ff_col_idx.push(c);
            k_ff_values.push(v);
        }
        k_ff_row_ptr.push(k_ff_col_idx.len());
        k_fc_rows[fi] = fc_entries;
    }

    BiharmonicPartition {
        free_vertices,
        constrained_vertices,
        vertex_to_free,
        vertex_to_constrained,
        k_ff: SparseCsr {
            n: nf,
            row_ptr: k_ff_row_ptr,
            col_idx: k_ff_col_idx,
            values: k_ff_values,
        },
        k_fc_rows,
        mass_inv,
    }
}

#[inline]
fn add_edge_weight(map: &mut HashMap<(usize, usize), f64>, a: usize, b: usize, w: f64) {
    let key = if a < b { (a, b) } else { (b, a) };
    *map.entry(key).or_insert(0.0) += w;
}
