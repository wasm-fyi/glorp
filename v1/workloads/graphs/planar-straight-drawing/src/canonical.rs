use alloc::vec;
use alloc::vec::Vec;
use smallvec::SmallVec;

use crate::planar::PlanarTriangulation;

pub struct CanonicalOrdering {
    /// Vertex order v_1, v_2, ..., v_n (0-indexed into `order[0..n]`)
    pub order: Vec<usize>,
    /// For step k in 2..n: contiguous lower-ranked neighbors [w_L, ..., w_R] in CCW order around order[k].
    pub lower_neighbors: Vec<SmallVec<[u16; 12]>>,
}

/// Computes a canonical ordering v_1, ..., v_n of a maximal planar graph in O(V + E).
pub fn compute_canonical_ordering(g: &PlanarTriangulation) -> Option<CanonicalOrdering> {
    let n = g.n;
    let mut marked = vec![false; n];
    let mut on_outer = vec![false; n];
    let mut chords = vec![0i32; n];

    on_outer[g.v1] = true;
    on_outer[g.v2] = true;
    on_outer[g.vn] = true;

    let mut order = vec![0usize; n];
    order[0] = g.v1;
    order[1] = g.v2;

    let mut lower_neighbors = vec![SmallVec::<[u16; 12]>::new(); n];
    let mut stack = Vec::<usize>::with_capacity(n);
    stack.push(g.vn);

    for k in (2..n).rev() {
        // Pop next valid outer vertex (not v1, v2) with chords == 0
        let mut chosen = None;
        while let Some(cand) = stack.pop() {
            if !marked[cand] && on_outer[cand] && cand != g.v1 && cand != g.v2 && chords[cand] == 0 {
                chosen = Some(cand);
                break;
            }
        }
        let u = chosen?;
        order[k] = u;
        marked[u] = true;
        on_outer[u] = false;

        // Extract contiguous unpeeled neighbors [w_L, w_1, ..., w_t, w_R] in CCW order around u
        let list = &g.adj[u];
        let deg = list.len();
        let start_idx = if u == g.vn {
            list.iter().position(|&x| x as usize == g.v1)?
        } else {
            let mut found = None;
            for i in 0..deg {
                let prev = list[(i + deg - 1) % deg] as usize;
                let cur = list[i] as usize;
                if marked[prev] && !marked[cur] {
                    found = Some(i);
                    break;
                }
            }
            found?
        };

        let mut arc = SmallVec::<[u16; 12]>::new();
        for step in 0..deg {
            let w = list[(start_idx + step) % deg] as usize;
            if marked[w] {
                break;
            }
            arc.push(w as u16);
        }

        if arc.len() < 2 {
            return None;
        }

        if arc.len() == 2 {
            let w0 = arc[0] as usize;
            let w1 = arc[1] as usize;
            chords[w0] -= 1;
            chords[w1] -= 1;
            if chords[w0] == 0 && w0 != g.v1 && w0 != g.v2 {
                stack.push(w0);
            }
            if chords[w1] == 0 && w1 != g.v1 && w1 != g.v2 {
                stack.push(w1);
            }
        } else {
            // Newly exposed vertices arc[1 .. arc.len()-1] join outer cycle
            for i in 1..(arc.len() - 1) {
                let w = arc[i] as usize;
                on_outer[w] = true;
            }
            for i in 1..(arc.len() - 1) {
                let w = arc[i] as usize;
                let prev_b = arc[i - 1] as usize;
                let next_b = arc[i + 1] as usize;
                for &nbr_u16 in &g.adj[w] {
                    let z = nbr_u16 as usize;
                    if marked[z] || !on_outer[z] || z == prev_b || z == next_b {
                        continue;
                    }
                    // Count each chord between two newly exposed vertices only once (when w < z),
                    // and every chord to an existing outer vertex once.
                    let z_is_new = arc[1..(arc.len() - 1)].contains(&nbr_u16);
                    if !z_is_new || w < z {
                        chords[w] += 1;
                        chords[z] += 1;
                    }
                }
            }
            for i in 1..(arc.len() - 1) {
                let w = arc[i] as usize;
                if chords[w] == 0 {
                    stack.push(w);
                }
            }
        }

        lower_neighbors[k] = arc;
    }

    Some(CanonicalOrdering {
        order,
        lower_neighbors,
    })
}
