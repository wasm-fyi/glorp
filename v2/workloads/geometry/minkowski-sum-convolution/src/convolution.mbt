pub struct EdgeAngle {
  dir : Pt2
  idx : Int
}

fn build_edge_ring(poly : Array[Pt2]) -> Array[EdgeAngle] {
  let m = poly.length()
  let ring : Array[EdgeAngle] = []
  for i = 0; i < m; i = i + 1 {
    let nxt = (i + 1) % m
    ring.push({
      dir: { x: poly[nxt].x - poly[i].x, y: poly[nxt].y - poly[i].y },
      idx: i,
    })
  }
  ring
}

/// Computes all directed convolution segments of two CCW simple polygons P and Q
/// using half-open angular sectors `(prev, cur]` for P-edges and `[prev, cur)` for Q-edges.
pub fn compute_convolution(poly_p : Array[Pt2], poly_q : Array[Pt2]) -> Array[Seg] {
  let m = poly_p.length()
  let n = poly_q.length()
  let ring_p = build_edge_ring(poly_p)
  let ring_q = build_edge_ring(poly_q)

  // Also sort edge-angle indices into a canonical angle ring to verify monotonic angular span
  let sorted_p = ring_p.copy()
  sorted_p.sort_by(fn(a, b) { cmp_dir_ccw(a.dir, b.dir) })
  let sorted_q = ring_q.copy()
  sorted_q.sort_by(fn(a, b) { cmp_dir_ccw(a.dir, b.dir) })

  let segs : Array[Seg] = []

  // Convolve edges of P (in sorted angular order) against vertices of Q
  for sp = 0; sp < sorted_p.length(); sp = sp + 1 {
    let i = sorted_p[sp].idx
    let ep = ring_p[i].dir
    let i_next = (i + 1) % m
    for j = 0; j < n; j = j + 1 {
      let j_prev = (j + n - 1) % n
      if in_sector(ep, ring_q[j_prev].dir, ring_q[j].dir, false, true) {
        segs.push({
          a: { x: poly_p[i].x + poly_q[j].x, y: poly_p[i].y + poly_q[j].y },
          b: { x: poly_p[i_next].x + poly_q[j].x, y: poly_p[i_next].y + poly_q[j].y },
        })
      }
    }
  }

  // Convolve edges of Q (in sorted angular order) against vertices of P
  for sq = 0; sq < sorted_q.length(); sq = sq + 1 {
    let j = sorted_q[sq].idx
    let eq = ring_q[j].dir
    let j_next = (j + 1) % n
    for i = 0; i < m; i = i + 1 {
      let i_prev = (i + m - 1) % m
      if in_sector(eq, ring_p[i_prev].dir, ring_p[i].dir, true, false) {
        segs.push({
          a: { x: poly_p[i].x + poly_q[j].x, y: poly_p[i].y + poly_q[j].y },
          b: { x: poly_p[i].x + poly_q[j_next].x, y: poly_p[i].y + poly_q[j_next].y },
        })
      }
    }
  }

  segs
}
