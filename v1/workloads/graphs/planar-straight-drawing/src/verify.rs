use alloc::vec::Vec;

use crate::planar::PlanarTriangulation;
use crate::schnyder::SchnyderEmbedding;

#[inline]
fn orient2d(ax: i64, ay: i64, bx: i64, by: i64, cx: i64, cy: i64) -> i64 {
    (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
}

#[inline]
fn on_segment(ax: i64, ay: i64, bx: i64, by: i64, px: i64, py: i64) -> bool {
    px >= ax.min(bx) && px <= ax.max(bx) && py >= ay.min(by) && py <= ay.max(by)
}

/// Returns true iff closed segments AB and CD intersect (assuming they do NOT share an endpoint).
fn segments_intersect(
    ax: i64,
    ay: i64,
    bx: i64,
    by: i64,
    cx: i64,
    cy: i64,
    dx: i64,
    dy: i64,
) -> bool {
    let o1 = orient2d(ax, ay, bx, by, cx, cy);
    let o2 = orient2d(ax, ay, bx, by, dx, dy);
    let o3 = orient2d(cx, cy, dx, dy, ax, ay);
    let o4 = orient2d(cx, cy, dx, dy, bx, by);

    if ((o1 > 0 && o2 < 0) || (o1 < 0 && o2 > 0)) && ((o3 > 0 && o4 < 0) || (o3 < 0 && o4 > 0)) {
        return true;
    }
    if o1 == 0 && on_segment(ax, ay, bx, by, cx, cy) {
        return true;
    }
    if o2 == 0 && on_segment(ax, ay, bx, by, dx, dy) {
        return true;
    }
    if o3 == 0 && on_segment(cx, cy, dx, dy, ax, ay) {
        return true;
    }
    if o4 == 0 && on_segment(cx, cy, dx, dy, bx, by) {
        return true;
    }
    false
}

/// Strictly verifies grid bounds, vertex distinctness, Schnyder monotonicity,
/// positive face orientations, and zero pairwise edge crossings.
pub fn verify_straight_drawing(g: &PlanarTriangulation, emb: &SchnyderEmbedding) -> bool {
    let n = g.n;
    let n2 = (n as i64) - 2;

    // 1. Bounds and barycentric sum
    for u in 0..n {
        if emb.x[u] < 0 || emb.x[u] > n2 || emb.y[u] < 0 || emb.y[u] > n2 || emb.z[u] < 0 || emb.z[u] > n2 {
            return false;
        }
        if emb.x[u] + emb.y[u] + emb.z[u] != (n as i64) - 1 {
            return false;
        }
    }

    // 2. Distinct integer grid coordinates
    for u in 0..n {
        for v in (u + 1)..n {
            if emb.x[u] == emb.x[v] && emb.y[u] == emb.y[v] {
                return false;
            }
        }
    }

    // 3. Schnyder tree coordinate dominance invariants
    for u in 0..n {
        if u == g.v1 || u == g.v2 || u == g.vn {
            continue;
        }
        let p1 = emb.p1[u];
        if !(emb.x[p1] > emb.x[u] && emb.y[p1] <= emb.y[u] && emb.z[p1] < emb.z[u]) {
            return false;
        }
        let p2 = emb.p2[u];
        if !(emb.y[p2] > emb.y[u] && emb.z[p2] <= emb.z[u] && emb.x[p2] < emb.x[u]) {
            return false;
        }
        let p3 = emb.p3[u];
        if !(emb.z[p3] > emb.z[u] && emb.x[p3] <= emb.x[u] && emb.y[p3] < emb.y[u]) {
            return false;
        }
    }

    // 4. Positive CCW signed area on every internal triangle (and outer triangle)
    let outer_area2 = orient2d(
        emb.x[g.v1],
        emb.y[g.v1],
        emb.x[g.v2],
        emb.y[g.v2],
        emb.x[g.vn],
        emb.y[g.vn],
    );
    if outer_area2 <= 0 {
        return false;
    }

    for u in 0..n {
        let list = &g.adj[u];
        for i in 0..list.len() {
            let v = list[i] as usize;
            let w = list[(i + 1) % list.len()] as usize;
            // Skip outer face boundary (v1 -> vn -> v2 -> v1)
            let is_outer_arc = (u == g.v1 && v == g.vn && w == g.v2)
                || (u == g.vn && v == g.v2 && w == g.v1)
                || (u == g.v2 && v == g.v1 && w == g.vn);
            if is_outer_arc {
                continue;
            }
            if orient2d(emb.x[u], emb.y[u], emb.x[v], emb.y[v], emb.x[w], emb.y[w]) <= 0 {
                return false;
            }
        }
    }

    // 5. Exhaustive pairwise edge non-crossing verification
    let mut edges = Vec::<(usize, usize)>::with_capacity(3 * n);
    for u in 0..n {
        for &v16 in &g.adj[u] {
            let v = v16 as usize;
            if u < v {
                edges.push((u, v));
            }
        }
    }

    for i in 0..edges.len() {
        let (a, b) = edges[i];
        let (ax, ay, bx, by) = (emb.x[a], emb.y[a], emb.x[b], emb.y[b]);
        for j in (i + 1)..edges.len() {
            let (c, d) = edges[j];
            if a == c || a == d || b == c || b == d {
                // Incident edges: verify they do not overlap collinearly in the same direction
                let other = if a == c {
                    (b, d, a)
                } else if a == d {
                    (b, c, a)
                } else if b == c {
                    (a, d, b)
                } else {
                    (a, c, b)
                };
                let (p, q, s) = other;
                if orient2d(emb.x[s], emb.y[s], emb.x[p], emb.y[p], emb.x[q], emb.y[q]) == 0 {
                    let dot = (emb.x[p] - emb.x[s]) * (emb.x[q] - emb.x[s])
                        + (emb.y[p] - emb.y[s]) * (emb.y[q] - emb.y[s]);
                    if dot > 0 {
                        return false;
                    }
                }
                continue;
            }
            if segments_intersect(ax, ay, bx, by, emb.x[c], emb.y[c], emb.x[d], emb.y[d]) {
                return false;
            }
        }
    }

    true
}
