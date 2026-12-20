pub struct BoundaryEdge {
  u : Int
  v : Int
  r_min : Double
}

pub struct AlphaResult {
  tri_count : Int
  edge_count : Int
  loop_count : Int
  outer_loops : Int
  hole_loops : Int
  total_area : Double
  total_perimeter : Double
  edges : Array[BoundaryEdge]
}

fn edge_key(u : Int, v : Int) -> UInt64 {
  let lo = if u < v { u } else { v }
  let hi = if u < v { v } else { u }
  (lo.to_uint64() << 32) | hi.to_uint64()
}

priv struct EdgeRecord {
  u : Int // oriented start vertex of the active triangle edge
  v : Int // oriented end vertex
  mut count : Int
  mut min_r : Double
}

fn dist2(a : Pt2, b : Pt2) -> Double {
  let dx = a.x - b.x
  let dy = a.y - b.y
  (dx * dx + dy * dy).sqrt()
}

/// Edelsbrunner 2D alpha-shape filtration:
/// Filters Delaunay triangles by circumradius <= alpha, extracts boundary edges via
/// canonical edge multiplicity map, and traces oriented closed outer/cavity loops.
pub fn extract_alpha_shape(pts : Array[Pt2], tris : Array[Tri], alpha : Double) -> AlphaResult {
  let edge_map : Map[UInt64, EdgeRecord] = Map([])
  let mut active_tris = 0

  let n_tris = tris.length()
  for ti = 0; ti < n_tris; ti = ti + 1 {
    let t = tris[ti]
    if t.r <= alpha {
      active_tris = active_tris + 1
      let pairs = [(t.a, t.b), (t.b, t.c), (t.c, t.a)]
      for k = 0; k < 3; k = k + 1 {
        let (u, v) = pairs[k]
        let key = edge_key(u, v)
        match edge_map.get(key) {
          Some(rec) => {
            rec.count = rec.count + 1
            if t.r < rec.min_r {
              rec.min_r = t.r
            }
          }
          None => {
            edge_map.set(key, { u, v, count: 1, min_r: t.r })
          }
        }
      }
    }
  }

  let boundary_edges : Array[BoundaryEdge] = []
  // Adjacency map from vertex u -> list of outgoing boundary edge indices
  let adj : Map[Int, Array[Int]] = Map([])

  edge_map.each(fn(_k, rec) {
    if rec.count == 1 {
      let idx = boundary_edges.length()
      boundary_edges.push({ u: rec.u, v: rec.v, r_min: rec.min_r })
      match adj.get(rec.u) {
        Some(list) => list.push(idx)
        None => adj.set(rec.u, [idx])
      }
    }
  })

  // Sort boundary edges deterministically by (u, v) for invariant traversal
  let n_edges = boundary_edges.length()
  let visited : Array[Bool] = Array::make(n_edges, false)
  let mut loop_count = 0
  let mut outer_loops = 0
  let mut hole_loops = 0
  let mut total_area = 0.0
  let mut total_perim = 0.0

  for start_idx = 0; start_idx < n_edges; start_idx = start_idx + 1 {
    if visited[start_idx] {
      continue
    }
    let loop_verts : Array[Int] = []
    let mut cur_idx = start_idx
    let start_v = boundary_edges[start_idx].u
    let mut closed = false
    let mut perim = 0.0
    let mut steps = 0

    while steps <= n_edges {
      steps = steps + 1
      visited[cur_idx] = true
      let e = boundary_edges[cur_idx]
      loop_verts.push(e.u)
      perim = perim + dist2(pts[e.u], pts[e.v])

      if e.v == start_v {
        closed = true
        break
      }

      let mut next_edge = -1
      match adj.get(e.v) {
        Some(cands) => {
          for k = 0; k < cands.length(); k = k + 1 {
            let cand = cands[k]
            if !visited[cand] {
              next_edge = cand
              break
            }
          }
        }
        None => ()
      }
      if next_edge < 0 {
        break
      }
      cur_idx = next_edge
    }

    if closed && loop_verts.length() >= 3 {
      loop_count = loop_count + 1
      total_perim = total_perim + perim
      let mut signed_area2 = 0.0
      let lv = loop_verts.length()
      for k = 0; k < lv; k = k + 1 {
        let p0 = pts[loop_verts[k]]
        let p1 = pts[loop_verts[(k + 1) % lv]]
        signed_area2 = signed_area2 + (p0.x * p1.y - p1.x * p0.y)
      }
      let area = 0.5 * signed_area2
      total_area = total_area + area
      // In CCW triangle orientation, exterior hull edges trace CCW (area > 0)
      // while interior cavities trace CW (area < 0)
      if area > 0.0 {
        outer_loops = outer_loops + 1
      } else if area < 0.0 {
        hole_loops = hole_loops + 1
      }
    }
  }

  {
    tri_count: active_tris,
    edge_count: n_edges,
    loop_count,
    outer_loops,
    hole_loops,
    total_area,
    total_perimeter: total_perim,
    edges: boundary_edges,
  }
}
