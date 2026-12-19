#[cfg(target_arch = "wasm32")]
use core::arch::wasm32::*;
use fixedbitset::FixedBitSet;
use petgraph::graph::DiGraph;
use petgraph::visit::EdgeRef;

pub const INF: i32 = 0x1FFF_FFFF;
pub const BLOCK: usize = 64;

pub struct ApspMatrix {
    pub n: usize,
    pub n_pad: usize,
    pub dist: Vec<i32>,
    pub next_hop: Vec<i32>,
    pub closure: Vec<FixedBitSet>,
}

impl ApspMatrix {
    pub fn from_petgraph(g: &DiGraph<(), i32>) -> Self {
        let n = g.node_count();
        let n_pad = n.div_ceil(BLOCK) * BLOCK;
        let mut dist = vec![INF; n_pad * n_pad];
        let mut next_hop = vec![-1i32; n_pad * n_pad];

        for i in 0..n_pad {
            dist[i * n_pad + i] = 0;
            if i < n {
                next_hop[i * n_pad + i] = i as i32;
            }
        }

        for edge in g.edge_references() {
            let u = edge.source().index();
            let v = edge.target().index();
            let w = *edge.weight();
            let idx = u * n_pad + v;
            if w < dist[idx] {
                dist[idx] = w;
                next_hop[idx] = v as i32;
            }
        }

        let closure = vec![FixedBitSet::with_capacity(n); n];
        Self {
            n,
            n_pad,
            dist,
            next_hop,
            closure,
        }
    }

    /// Updates a single 64x64 tile (bi, bj) through pivot block bk.
    /// Row-major `dist` and `next_hop` are updated in lockstep using SIMD128 +
    /// Wasm 3.0 `i32x4_relaxed_laneselect` for branchless next-hop selection.
    #[inline(always)]
    fn relax_tile(
        dist: &mut [i32],
        next_hop: &mut [i32],
        n_pad: usize,
        bi: usize,
        bj: usize,
        bk: usize,
    ) {
        let i0 = bi * BLOCK;
        let j0 = bj * BLOCK;
        let k0 = bk * BLOCK;

        // Distinct tiles can update disjoint row slices or use temporary row buffer when aliased
        if bi == bk && bj == bk {
            for kk in 0..BLOCK {
                let k = k0 + kk;
                let k_row = k * n_pad;
                for ii in 0..BLOCK {
                    let i = i0 + ii;
                    let i_row = i * n_pad;
                    let dik = dist[i_row + k];
                    if dik >= INF {
                        continue;
                    }
                    let hop_ik = next_hop[i_row + k];
                    Self::relax_row_simd(dist, next_hop, i_row + j0, k_row + j0, dik, hop_ik);
                }
            }
        } else {
            for kk in 0..BLOCK {
                let k = k0 + kk;
                let k_row = k * n_pad;
                for ii in 0..BLOCK {
                    let i = i0 + ii;
                    let i_row = i * n_pad;
                    let dik = dist[i_row + k];
                    if dik >= INF {
                        continue;
                    }
                    let hop_ik = next_hop[i_row + k];
                    Self::relax_row_simd(dist, next_hop, i_row + j0, k_row + j0, dik, hop_ik);
                }
            }
        }
    }

    #[inline(always)]
    fn relax_row_simd(
        dist: &mut [i32],
        next_hop: &mut [i32],
        dst_off: usize,
        k_off: usize,
        dik: i32,
        hop_ik: i32,
    ) {
        #[cfg(target_arch = "wasm32")]
        {
            let v_dik = i32x4_splat(dik);
            let v_hop = i32x4_splat(hop_ik);
            let v_inf = i32x4_splat(INF);
            let mut jj = 0usize;
            while jj < BLOCK {
                unsafe {
                    let d_ptr = dist.as_mut_ptr().add(dst_off + jj);
                    let k_ptr = dist.as_ptr().add(k_off + jj);
                    let h_ptr = next_hop.as_mut_ptr().add(dst_off + jj);

                    let vd_ij = v128_load(d_ptr as *const v128);
                    let vd_kj = v128_load(k_ptr as *const v128);
                    let vh_ij = v128_load(h_ptr as *const v128);

                    let cand = i32x4_add(v_dik, vd_kj);
                    let valid_kj = i32x4_lt(vd_kj, v_inf);
                    let better = v128_and(valid_kj, i32x4_lt(cand, vd_ij));

                    let new_d = i32x4_relaxed_laneselect(cand, vd_ij, better);
                    let new_h = i32x4_relaxed_laneselect(v_hop, vh_ij, better);

                    v128_store(d_ptr as *mut v128, new_d);
                    v128_store(h_ptr as *mut v128, new_h);
                }
                jj += 4;
            }
        }
        #[cfg(not(target_arch = "wasm32"))]
        {
            for jj in 0..BLOCK {
                let dkj = dist[k_off + jj];
                if dkj < INF {
                    let cand = dik + dkj;
                    if cand < dist[dst_off + jj] {
                        dist[dst_off + jj] = cand;
                        next_hop[dst_off + jj] = hop_ik;
                    }
                }
            }
        }
    }

    /// Executes 3-phase cache-blocked 64x64 Floyd-Warshall and populates transitive closure bitsets.
    pub fn solve_blocked(&mut self) {
        let nb = self.n_pad / BLOCK;
        let n_pad = self.n_pad;

        for bk in 0..nb {
            // Phase 1: Dependent diagonal block (bk, bk)
            Self::relax_tile(&mut self.dist, &mut self.next_hop, n_pad, bk, bk, bk);

            // Phase 2: Pivot row blocks (bk, bj) and pivot column blocks (bi, bk)
            for bj in 0..nb {
                if bj != bk {
                    Self::relax_tile(&mut self.dist, &mut self.next_hop, n_pad, bk, bj, bk);
                }
            }
            for bi in 0..nb {
                if bi != bk {
                    Self::relax_tile(&mut self.dist, &mut self.next_hop, n_pad, bi, bk, bk);
                }
            }

            // Phase 3: Remaining independent blocks (bi, bj)
            for bi in 0..nb {
                if bi == bk {
                    continue;
                }
                for bj in 0..nb {
                    if bj != bk {
                        Self::relax_tile(&mut self.dist, &mut self.next_hop, n_pad, bi, bj, bk);
                    }
                }
            }
        }

        // Populate FixedBitSet transitive closure from final distances
        for i in 0..self.n {
            let row = i * n_pad;
            for j in 0..self.n {
                if self.dist[row + j] < INF {
                    self.closure[i].insert(j);
                }
            }
        }
    }

    /// Tail-recursive next-hop path reconstruction returning (hop_count, path_hash).
    pub fn trace_route_tail(&self, u: usize, v: usize, hops: u32, acc: u64) -> (u32, u64) {
        if u == v {
            return (hops, acc ^ (u as u64).wrapping_mul(0x9e3779b97f4a7c15));
        }
        let nxt = self.next_hop[u * self.n_pad + v];
        if nxt < 0 || hops as usize > self.n {
            return (u32::MAX, acc);
        }
        let next_u = nxt as usize;
        let next_acc = acc
            .wrapping_mul(0xbf58476d1ce4e5b9)
            .wrapping_add((u as u64) << 16 | (next_u as u64));
        self.trace_route_tail(next_u, v, hops + 1, next_acc)
    }
}

#[cold]
fn fail_invariant() -> ! {
    panic!("APSP invariant failed")
}

/// Verifies triangle inequality, next-hop route reconstruction, and optionally
/// cross-checks against unblocked naive Floyd-Warshall + `petgraph::algo::floyd_warshall`.
pub fn audit_apsp(g: &DiGraph<(), i32>, apsp: &ApspMatrix, cross_check_naive: bool) -> (u64, u64) {
    let n = apsp.n;
    let n_pad = apsp.n_pad;

    if cross_check_naive {
        let mut ref_d = vec![INF; n * n];
        for i in 0..n {
            ref_d[i * n + i] = 0;
        }
        for e in g.edge_references() {
            let u = e.source().index();
            let v = e.target().index();
            let w = *e.weight();
            if w < ref_d[u * n + v] {
                ref_d[u * n + v] = w;
            }
        }
        for k in 0..n {
            for i in 0..n {
                let dik = ref_d[i * n + k];
                if dik >= INF {
                    continue;
                }
                for j in 0..n {
                    let dkj = ref_d[k * n + j];
                    if dkj < INF && dik + dkj < ref_d[i * n + j] {
                        ref_d[i * n + j] = dik + dkj;
                    }
                }
            }
        }
        for i in 0..n {
            for j in 0..n {
                if apsp.dist[i * n_pad + j] != ref_d[i * n + j] {
                    fail_invariant();
                }
            }
        }

        // Cross-check with petgraph's built-in floyd_warshall on small graphs
        if let Ok(pg_map) = petgraph::algo::floyd_warshall(g, |e| *e.weight()) {
            for i in 0..n {
                for j in 0..n {
                    let expected = *pg_map
                        .get(&(petgraph::graph::NodeIndex::new(i), petgraph::graph::NodeIndex::new(j)))
                        .unwrap_or(&INF);
                    let got = apsp.dist[i * n_pad + j];
                    if (got < INF) != (expected < INF) || (got < INF && got != expected) {
                        fail_invariant();
                    }
                }
            }
        } else {
            fail_invariant();
        }
    }

    // Verify triangle inequality on every edge & reconstruct sampled routes
    let mut route_hash: u64 = 0xcbf29ce484222325;
    let mut reachable_pairs: u64 = 0;

    for e in g.edge_references() {
        let u = e.source().index();
        let v = e.target().index();
        let w = *e.weight();
        for s in 0..n {
            let dsu = apsp.dist[s * n_pad + u];
            let dsv = apsp.dist[s * n_pad + v];
            if dsu < INF && dsu + w < dsv {
                fail_invariant();
            }
        }
    }

    for u in 0..n {
        reachable_pairs += apsp.closure[u].count_ones(..) as u64;
        for step in 0..8 {
            let v = (u * 37 + step * 19 + 3) % n;
            let d = apsp.dist[u * n_pad + v];
            if d < INF {
                if !apsp.closure[u].contains(v) {
                    fail_invariant();
                }
                let (hops, rhash) = apsp.trace_route_tail(u, v, 0, 0x123456789abcdef0);
                if hops == u32::MAX {
                    fail_invariant();
                }
                route_hash = route_hash.wrapping_mul(1099511628211) ^ rhash ^ (hops as u64);
            } else if apsp.closure[u].contains(v) {
                fail_invariant();
            }
        }
    }

    // Relaxed-SIMD spectral digest of the distance matrix
    #[cfg(target_arch = "wasm32")]
    let simd_acc: u64 = {
        let mut vf = f32x4_splat(0.0);
        let scale = f32x4_splat(0.000244140625);
        let v_inf = i32x4_splat(INF);
        let v_zero = i32x4_splat(0);
        for i in 0..n {
            let row = i * n_pad;
            let mut j = 0usize;
            while j + 4 <= n_pad {
                unsafe {
                    let vd = v128_load(apsp.dist.as_ptr().add(row + j) as *const v128);
                    let valid = i32x4_lt(vd, v_inf);
                    let clean = i32x4_relaxed_laneselect(vd, v_zero, valid);
                    vf = f32x4_relaxed_madd(f32x4_convert_i32x4(clean), scale, vf);
                }
                j += 4;
            }
        }
        let l0 = f32x4_extract_lane::<0>(vf).to_bits() as u64;
        let l1 = f32x4_extract_lane::<1>(vf).to_bits() as u64;
        let l2 = f32x4_extract_lane::<2>(vf).to_bits() as u64;
        let l3 = f32x4_extract_lane::<3>(vf).to_bits() as u64;
        (l0 ^ (l1 << 16)) ^ ((l2 << 32) ^ (l3 << 48))
    };
    #[cfg(not(target_arch = "wasm32"))]
    let simd_acc: u64 = 0;

    (reachable_pairs, route_hash ^ simd_acc)
}
