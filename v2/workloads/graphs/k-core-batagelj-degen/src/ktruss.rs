pub struct TrussResult {
    pub edge_truss: Vec<u32>,
    pub max_truss: u32,
    pub max_truss_edges: usize,
    pub max_truss_vertices: usize,
}

/// Binary-search / merge count of common neighbors, returning matching third vertex IDs.
fn count_common_neighbors(a: &[u32], b: &[u32]) -> u32 {
    let mut i = 0;
    let mut j = 0;
    let mut cnt = 0u32;
    while i < a.len() && j < b.len() {
        let va = a[i];
        let vb = b[j];
        if va == vb {
            cnt += 1;
            i += 1;
            j += 1;
        } else if va < vb {
            i += 1;
        } else {
            j += 1;
        }
    }
    cnt
}

/// Compute exact k-truss decomposition via degree-bucket edge peeling (Wang & Cheng 2012)
/// and verify that the extracted max-k-truss subgraph satisfies the k-truss triangle support bound.
pub fn ktruss_decompose(adj: &[Vec<u32>]) -> Option<TrussResult> {
    let n = adj.len();
    // Build canonical sorted edge list (u < v) and per-vertex incident `(neighbor, edge_id)` lists
    let mut edges: Vec<(u32, u32)> = Vec::new();
    let mut inc: Vec<Vec<(u32, usize)>> = vec![Vec::new(); n];

    for u in 0..n {
        for &v_u32 in &adj[u] {
            let v = v_u32 as usize;
            if u < v {
                let eid = edges.len();
                edges.push((u as u32, v as u32));
                inc[u].push((v as u32, eid));
                inc[v].push((u as u32, eid));
            }
        }
    }

    let m = edges.len();
    if m == 0 {
        return Some(TrussResult {
            edge_truss: Vec::new(),
            max_truss: 2,
            max_truss_edges: 0,
            max_truss_vertices: 0,
        });
    }

    // Initial triangle support per edge
    let mut sup = vec![0u32; m];
    let mut max_sup = 0u32;
    for (eid, &(u, v)) in edges.iter().enumerate() {
        let s = count_common_neighbors(&adj[u as usize], &adj[v as usize]);
        sup[eid] = s;
        if s > max_sup {
            max_sup = s;
        }
    }

    // Bin-sort edges by triangle support
    let mut bin = vec![0usize; max_sup as usize + 1];
    for &s in &sup {
        bin[s as usize] += 1;
    }
    let mut start = 0usize;
    for b in &mut bin {
        let cnt = *b;
        *b = start;
        start += cnt;
    }
    let mut pos = vec![0usize; m];
    let mut ord = vec![0usize; m];
    for e in 0..m {
        let s = sup[e] as usize;
        pos[e] = bin[s];
        ord[pos[e]] = e;
        bin[s] += 1;
    }
    for s in (1..=max_sup as usize).rev() {
        bin[s] = bin[s - 1];
    }
    bin[0] = 0;

    let mut peeled = vec![false; m];
    let mut truss = vec![2u32; m];
    let mut cur_k = 2u32;

    for i in 0..m {
        let e = ord[i];
        let se = sup[e];
        if se + 2 > cur_k {
            cur_k = se + 2;
        }
        truss[e] = cur_k;
        peeled[e] = true;

        let (u, v) = edges[e];
        // Orient lower-degree endpoint first for O(min(d(u), d(v))) triangle enumeration
        let (a, b) = if inc[u as usize].len() <= inc[v as usize].len() {
            (u as usize, v as usize)
        } else {
            (v as usize, u as usize)
        };

        let inc_a = &inc[a];
        let inc_b = &inc[b];
        let mut ia = 0;
        let mut ib = 0;
        while ia < inc_a.len() && ib < inc_b.len() {
            let (wa, e_aw) = inc_a[ia];
            let (wb, e_bw) = inc_b[ib];
            if wa == wb {
                if !peeled[e_aw] && !peeled[e_bw] {
                    // Decrement support of both remaining triangle edges e_aw and e_bw
                    for &tri_e in &[e_aw, e_bw] {
                        let st = sup[tri_e];
                        if st > se {
                            let pe = pos[tri_e];
                            let pw = bin[st as usize];
                            let w_e = ord[pw];
                            if tri_e != w_e {
                                ord[pe] = w_e;
                                ord[pw] = tri_e;
                                pos[tri_e] = pw;
                                pos[w_e] = pe;
                            }
                            bin[st as usize] += 1;
                            sup[tri_e] -= 1;
                        }
                    }
                }
                ia += 1;
                ib += 1;
            } else if wa < wb {
                ia += 1;
            } else {
                ib += 1;
            }
        }
    }

    let max_truss = truss.iter().copied().max().unwrap_or(2);
    let mut in_max_verts = vec![false; n];
    let mut max_edges = 0usize;
    for (eid, &(u, v)) in edges.iter().enumerate() {
        if truss[eid] == max_truss {
            max_edges += 1;
            in_max_verts[u as usize] = true;
            in_max_verts[v as usize] = true;
        }
    }
    let max_truss_vertices = in_max_verts.iter().filter(|&&b| b).count();

    // Verify k-truss triangle support invariant on the extracted max-k-truss subgraph
    if max_truss >= 3 {
        let mut sub_adj = vec![Vec::new(); n];
        for (eid, &(u, v)) in edges.iter().enumerate() {
            if truss[eid] == max_truss {
                sub_adj[u as usize].push(v);
                sub_adj[v as usize].push(u);
            }
        }
        for list in &mut sub_adj {
            list.sort_unstable();
        }
        for (eid, &(u, v)) in edges.iter().enumerate() {
            if truss[eid] == max_truss {
                let c = count_common_neighbors(&sub_adj[u as usize], &sub_adj[v as usize]);
                if c < max_truss - 2 {
                    return None;
                }
            }
        }
    }

    Some(TrussResult {
        edge_truss: truss,
        max_truss,
        max_truss_edges: max_edges,
        max_truss_vertices,
    })
}
