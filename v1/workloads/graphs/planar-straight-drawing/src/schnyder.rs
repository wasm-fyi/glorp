use alloc::vec;
use alloc::vec::Vec;
use fixedbitset::FixedBitSet;

use crate::canonical::CanonicalOrdering;
use crate::planar::PlanarTriangulation;

pub struct SchnyderEmbedding {
    /// Parent in T_1 (rooted at v1), T_2 (rooted at v2), T_3 (rooted at vn); usize::MAX if none.
    pub p1: Vec<usize>,
    pub p2: Vec<usize>,
    pub p3: Vec<usize>,
    /// Integer grid coordinates in [0, n-2] x [0, n-2]
    pub x: Vec<i64>,
    pub y: Vec<i64>,
    pub z: Vec<i64>,
}

/// Builds Schnyder 3-tree realizer from canonical ordering and computes (n-2)x(n-2) grid coordinates.
pub fn compute_schnyder_drawing(
    g: &PlanarTriangulation,
    co: &CanonicalOrdering,
) -> Option<SchnyderEmbedding> {
    let n = g.n;
    let mut p1 = vec![usize::MAX; n];
    let mut p2 = vec![usize::MAX; n];
    let mut p3 = vec![usize::MAX; n];

    // Step k = 2..n-1: lower_neighbors[k] = [w_L, w_1, ..., w_t, w_R]
    for k in 2..n {
        let v = co.order[k];
        let arc = &co.lower_neighbors[k];
        let w_l = arc[0] as usize;
        let w_r = arc[arc.len() - 1] as usize;

        if k < n - 1 {
            p1[v] = w_l;
            p2[v] = w_r;
        }
        for i in 1..(arc.len() - 1) {
            let w_mid = arc[i] as usize;
            p3[w_mid] = v;
        }
    }

    // Verify tree structure for every internal vertex
    for k in 2..(n - 1) {
        let v = co.order[k];
        if p1[v] == usize::MAX || p2[v] == usize::MAX || p3[v] == usize::MAX {
            return None;
        }
    }

    let mut x = vec![0i64; n];
    let mut y = vec![0i64; n];
    let mut z = vec![0i64; n];

    let n2 = (n as i64) - 2;
    x[g.v1] = n2;
    y[g.v1] = 1;
    z[g.v1] = 0;

    x[g.v2] = 0;
    y[g.v2] = n2;
    z[g.v2] = 1;

    x[g.vn] = 1;
    y[g.vn] = 0;
    z[g.vn] = n2;

    let mut path1 = Vec::<usize>::with_capacity(n);
    let mut path2 = Vec::<usize>::with_capacity(n);
    let mut path3 = Vec::<usize>::with_capacity(n);
    let mut cycle = Vec::<usize>::with_capacity(n);
    let mut boundary = FixedBitSet::with_capacity(n);
    let mut visited = FixedBitSet::with_capacity(n);
    let mut queue = Vec::<usize>::with_capacity(n);

    for k in 2..(n - 1) {
        let u = co.order[k];
        trace_path(u, &p1, &mut path1);
        trace_path(u, &p2, &mut path2);
        trace_path(u, &p3, &mut path3);

        // Region 1 CCW boundary cycle: u -> P2 -> r2 -> r3 -> P3^{-1} -> u
        build_region_cycle(&path2, &path3, &mut cycle);
        let r1 = flood_cycle_interior(g, &cycle, &mut boundary, &mut visited, &mut queue);

        // Region 2 CCW boundary cycle: u -> P3 -> r3 -> r1 -> P1^{-1} -> u
        build_region_cycle(&path3, &path1, &mut cycle);
        let r2 = flood_cycle_interior(g, &cycle, &mut boundary, &mut visited, &mut queue);

        // Region 3 CCW boundary cycle: u -> P1 -> r1 -> r2 -> P2^{-1} -> u
        build_region_cycle(&path1, &path2, &mut cycle);
        let r3 = flood_cycle_interior(g, &cycle, &mut boundary, &mut visited, &mut queue);

        x[u] = (r1 + (path2.len() - 1)) as i64;
        y[u] = (r2 + (path3.len() - 1)) as i64;
        z[u] = (r3 + (path1.len() - 1)) as i64;

        if x[u] + y[u] + z[u] != (n as i64) - 1 {
            return None;
        }
    }

    Some(SchnyderEmbedding {
        p1,
        p2,
        p3,
        x,
        y,
        z,
    })
}

fn trace_path(start: usize, parent: &[usize], out: &mut Vec<usize>) {
    out.clear();
    let mut cur = start;
    while cur != usize::MAX {
        out.push(cur);
        cur = parent[cur];
    }
}

/// Concatenates `fwd` (from u to r_a) and reverse of `rev` (from r_b back to u, omitting duplicate u).
fn build_region_cycle(fwd: &[usize], rev: &[usize], cycle: &mut Vec<usize>) {
    cycle.clear();
    cycle.extend_from_slice(fwd);
    for i in (1..rev.len()).rev() {
        cycle.push(rev[i]);
    }
}

/// Flood-fills all vertices strictly inside the simple CCW boundary cycle `cycle`
/// by seeding from the interior sector (x_next .. x_prev in CCW adj[x]) of every cycle vertex x.
fn flood_cycle_interior(
    g: &PlanarTriangulation,
    cycle: &[usize],
    boundary: &mut FixedBitSet,
    visited: &mut FixedBitSet,
    queue: &mut Vec<usize>,
) -> usize {
    boundary.clear();
    for &v in cycle {
        boundary.insert(v);
    }
    visited.clear();
    queue.clear();

    let clen = cycle.len();
    for ci in 0..clen {
        let x = cycle[ci];
        let x_prev = cycle[(ci + clen - 1) % clen];
        let x_next = cycle[(ci + 1) % clen];

        let list = &g.adj[x];
        let deg = list.len();
        let idx_start = list.iter().position(|&v| v as usize == x_next).unwrap();
        let idx_end = list.iter().position(|&v| v as usize == x_prev).unwrap();

        let mut idx = (idx_start + 1) % deg;
        while idx != idx_end {
            let w = list[idx] as usize;
            if !boundary.contains(w) && !visited.contains(w) {
                visited.insert(w);
                queue.push(w);
            }
            idx = (idx + 1) % deg;
        }
    }

    let mut head = 0usize;
    while head < queue.len() {
        let cur = queue[head];
        head += 1;
        for &nbr_u16 in &g.adj[cur] {
            let nxt = nbr_u16 as usize;
            if !boundary.contains(nxt) && !visited.contains(nxt) {
                visited.insert(nxt);
                queue.push(nxt);
            }
        }
    }

    queue.len()
}
