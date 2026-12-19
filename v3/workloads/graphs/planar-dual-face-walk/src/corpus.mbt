pub struct PlanarSpec {
  xs : Array[Int64]
  ys : Array[Int64]
  edges : Array[(Int, Int, Int64)]
}

fn edge_w(u : Int, v : Int, eid : Int) -> Int64 {
  let x = (u.to_uint64() * 1315423911UL) ^ (v.to_uint64() * 2654435761UL) ^ eid.to_uint64()
  ((mix64(x) % 97UL) + 3UL).reinterpret_as_int64()
}

// Schlegel embeddings of Platonic solids (straight-line planar)
pub fn make_octahedron() -> PlanarSpec {
  let xs = [0L, 300L, -300L, 0L, 90L, -90L]
  let ys = [320L, -200L, -200L, 90L, -60L, -60L]
  let raw = [
    (0, 1), (1, 2), (2, 0),
    (3, 4), (4, 5), (5, 3),
    (0, 3), (0, 5), (1, 3), (1, 4), (2, 4), (2, 5),
  ]
  let edges = Array::makei(raw.length(), fn(i) {
    let (u, v) = raw[i]
    (u, v, edge_w(u, v, i))
  })
  { xs, ys, edges }
}

pub fn make_cube() -> PlanarSpec {
  let xs = [-300L, 300L, 300L, -300L, -140L, 140L, 140L, -140L]
  let ys = [-300L, -300L, 300L, 300L, -140L, -140L, 140L, 140L]
  let raw = [
    (0, 1), (1, 2), (2, 3), (3, 0),
    (4, 5), (5, 6), (6, 7), (7, 4),
    (0, 4), (1, 5), (2, 6), (3, 7),
  ]
  let edges = Array::makei(raw.length(), fn(i) {
    let (u, v) = raw[i]
    (u, v, edge_w(u, v, i))
  })
  { xs, ys, edges }
}

// Triangulated planar grid (rows x cols) with alternating diagonals
pub fn make_triangulated_grid(rows : Int, cols : Int) -> PlanarSpec {
  let xs : Array[Int64] = []
  let ys : Array[Int64] = []
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      // Slight deterministic shear so no 3 collinear points on diagonals
      xs.push(c.to_int64() * 100L + (r % 2).to_int64() * 7L)
      ys.push(r.to_int64() * 100L + (c % 2).to_int64() * 3L)
    }
  }
  let edges : Array[(Int, Int, Int64)] = []
  for r = 0; r < rows; r = r + 1 {
    for c = 0; c < cols; c = c + 1 {
      let u = r * cols + c
      if c + 1 < cols {
        let v = u + 1
        edges.push((u, v, edge_w(u, v, edges.length())))
      }
      if r + 1 < rows {
        let v = u + cols
        edges.push((u, v, edge_w(u, v, edges.length())))
      }
      if r + 1 < rows && c + 1 < cols {
        if (r + c) % 2 == 0 {
          let v = u + cols + 1
          edges.push((u, v, edge_w(u, v, edges.length())))
        } else {
          let a = u + 1
          let b = u + cols
          edges.push((a, b, edge_w(a, b, edges.length())))
        }
      }
    }
  }
  { xs, ys, edges }
}

// Nested concentric polygonal rings with radial spokes (planar spiderweb)
pub fn make_concentric_web(rings : Int, spokes : Int) -> PlanarSpec {
  // Integer cos/sin lookup scaled by 1000 for spokes=12 (30 deg increments)
  let cos12 = [1000L, 866L, 500L, 0L, -500L, -866L, -1000L, -866L, -500L, 0L, 500L, 866L]
  let sin12 = [0L, 500L, 866L, 1000L, 866L, 500L, 0L, -500L, -866L, -1000L, -866L, -500L]
  let xs : Array[Int64] = [0L]
  let ys : Array[Int64] = [0L]
  let edges : Array[(Int, Int, Int64)] = []
  let s_mod = if spokes == 12 { 12 } else { 12 }
  for r = 1; r <= rings; r = r + 1 {
    let rad = r.to_int64() * 20L
    for s = 0; s < s_mod; s = s + 1 {
      let idx = (s + (r % 2)) % 12
      xs.push((rad * cos12[idx]) / 10L)
      ys.push((rad * sin12[idx]) / 10L)
    }
  }
  // Center to inner ring
  for s = 0; s < s_mod; s = s + 1 {
    let v = 1 + s
    edges.push((0, v, edge_w(0, v, edges.length())))
  }
  // Ring edges + radial + diagonal chords
  for r = 0; r < rings; r = r + 1 {
    let base = 1 + r * s_mod
    for s = 0; s < s_mod; s = s + 1 {
      let u = base + s
      let v = base + (s + 1) % s_mod
      edges.push((u, v, edge_w(u, v, edges.length())))
      if r + 1 < rings {
        let next_base = 1 + (r + 1) * s_mod
        let out_u = next_base + s
        edges.push((u, out_u, edge_w(u, out_u, edges.length())))
        if s % 2 == 0 {
          let diag = next_base + (s + 1) % s_mod
          edges.push((u, diag, edge_w(u, diag, edges.length())))
        }
      }
    }
  }
  { xs, ys, edges }
}

// Recursive Apollonian planar triangulation (stellar subdivision of triangles)
pub fn make_apollonian(depth : Int) -> PlanarSpec {
  let xs : Array[Int64] = [0L, 100000L, -100000L]
  let ys : Array[Int64] = [120000L, -80000L, -80000L]
  let edges : Array[(Int, Int, Int64)] = [
    (0, 1, edge_w(0, 1, 0)),
    (1, 2, edge_w(1, 2, 1)),
    (2, 0, edge_w(2, 0, 2)),
  ]
  let mut tris : Array[(Int, Int, Int)] = [(0, 1, 2)]
  for _d = 0; _d < depth; _d = _d + 1 {
    let next_tris : Array[(Int, Int, Int)] = []
    for ti = 0; ti < tris.length(); ti = ti + 1 {
      let (a, b, c) = tris[ti]
      let cx = (xs[a] + xs[b] + xs[c]) / 3L
      let cy = (ys[a] + ys[b] + ys[c]) / 3L
      let nid = xs.length()
      xs.push(cx)
      ys.push(cy)
      edges.push((nid, a, edge_w(nid, a, edges.length())))
      edges.push((nid, b, edge_w(nid, b, edges.length())))
      edges.push((nid, c, edge_w(nid, c, edges.length())))
      next_tris.push((a, b, nid))
      next_tris.push((b, c, nid))
      next_tris.push((c, a, nid))
    }
    tris = next_tris
  }
  { xs, ys, edges }
}
