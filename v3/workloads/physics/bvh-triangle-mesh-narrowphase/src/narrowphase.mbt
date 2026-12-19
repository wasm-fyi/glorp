pub struct ContactHit {
  tri_id : Int
  depth : Double
  normal : Vec3
}

fn project_points(pts : Array[Vec3], axis : Vec3) -> (Double, Double) {
  let mut lo = pts[0].dot(axis)
  let mut hi = lo
  for i = 1; i < pts.length(); i = i + 1 {
    let p = pts[i].dot(axis)
    if p < lo { lo = p }
    if p > hi { hi = p }
  }
  (lo, hi)
}

fn project_tri(t : Triangle, axis : Vec3) -> (Double, Double) {
  let pa = t.a.dot(axis)
  let pb = t.b.dot(axis)
  let pc = t.c.dot(axis)
  (min_d(pa, min_d(pb, pc)), max_d(pa, max_d(pb, pc)))
}

fn sat_overlap(
  wverts : Array[Vec3],
  t : Triangle,
  axis_raw : Vec3,
  hull_center : Vec3,
  best_depth : Double,
  best_normal : Vec3,
) -> (Bool, Double, Vec3) {
  let n2 = axis_raw.norm2()
  if n2 < 1.0e-12 {
    return (true, best_depth, best_normal)
  }
  let mut axis = axis_raw.scale(1.0 / n2.sqrt())
  // Orient axis from triangle toward hull center
  if hull_center.sub(t.centroid).dot(axis) < 0.0 {
    axis = axis.scale(-1.0)
  }
  let (h_lo, h_hi) = project_points(wverts, axis)
  let (t_lo, t_hi) = project_tri(t, axis)
  let overlap = min_d(h_hi, t_hi) - max_d(h_lo, t_lo)
  if overlap <= 0.0 {
    return (false, best_depth, best_normal)
  }
  if overlap < best_depth {
    (true, overlap, axis)
  } else {
    (true, best_depth, best_normal)
  }
}

pub fn narrowphase_hull_vs_tri(
  hull : ConvexPolytope,
  wverts : Array[Vec3],
  t : Triangle,
  tri_id : Int,
) -> ContactHit? {
  let mut best_depth = 1.0e30
  let mut best_normal = t.normal

  // 1. Triangle face normal
  let (ok0, d0, n0) = sat_overlap(wverts, t, t.normal, hull.pos, best_depth, best_normal)
  if !ok0 { return None }
  best_depth = d0
  best_normal = n0

  // 2. Polytope face normals (rotated to world)
  for i = 0; i < hull.face_normals.length(); i = i + 1 {
    let wn = rotate_euler(hull.face_normals[i], hull.rot.x, hull.rot.y, hull.rot.z)
    let (ok, d, n) = sat_overlap(wverts, t, wn, hull.pos, best_depth, best_normal)
    if !ok { return None }
    best_depth = d
    best_normal = n
  }

  // 3. Cross-product edge-edge axes
  let tri_edges = [t.b.sub(t.a), t.c.sub(t.b), t.a.sub(t.c)]
  for i = 0; i < 3; i = i + 1 {
    let te = tri_edges[i]
    for j = 0; j < hull.edge_dirs.length(); j = j + 1 {
      let he = rotate_euler(hull.edge_dirs[j], hull.rot.x, hull.rot.y, hull.rot.z)
      let axis = te.cross(he)
      let (ok, d, n) = sat_overlap(wverts, t, axis, hull.pos, best_depth, best_normal)
      if !ok { return None }
      best_depth = d
      best_normal = n
    }
  }

  Some({ tri_id, depth: best_depth, normal: best_normal })
}

pub fn build_canyon_terrain_mesh() -> Array[Triangle] {
  let tris : Array[Triangle] = []
  let gx = 20
  let gz = 20
  let cell = 1.2
  let pts : Array[Vec3] = []
  for iz = 0; iz <= gz; iz = iz + 1 {
    for ix = 0; ix <= gx; ix = ix + 1 {
      let x = (ix.to_double() - 0.5 * gx.to_double()) * cell
      let z = (iz.to_double() - 0.5 * gz.to_double()) * cell
      // Concave canyon walls + corrugated floor + central ridge
      let canyon = 0.08 * x * x
      let waves = 0.45 * @math.sin(0.6 * x) * @math.cos(0.55 * z) + 0.25 * @math.cos(0.9 * z)
      let y = canyon + waves
      pts.push(Vec3::new(x, y, z))
    }
  }
  let stride = gx + 1
  for iz = 0; iz < gz; iz = iz + 1 {
    for ix = 0; ix < gx; ix = ix + 1 {
      let p00 = pts[iz * stride + ix]
      let p10 = pts[iz * stride + ix + 1]
      let p01 = pts[(iz + 1) * stride + ix]
      let p11 = pts[(iz + 1) * stride + ix + 1]
      tris.push(Triangle::new(p00, p01, p10))
      tris.push(Triangle::new(p10, p01, p11))
    }
  }

  // Add arched bridge / obstacle pillars across canyon
  for p = 0; p < 4; p = p + 1 {
    let px = if (p & 1) == 0 { -2.8 } else { 2.8 }
    let pz = -5.5 + p.to_double() * 3.6
    let h = 2.6
    let w = 0.7
    let b0 = Vec3::new(px - w, 0.0, pz - w)
    let b1 = Vec3::new(px + w, 0.0, pz - w)
    let b2 = Vec3::new(px + w, 0.0, pz + w)
    let b3 = Vec3::new(px - w, 0.0, pz + w)
    let t0 = Vec3::new(px - w * 0.7, h, pz - w * 0.7)
    let t1 = Vec3::new(px + w * 0.7, h, pz - w * 0.7)
    let t2 = Vec3::new(px + w * 0.7, h, pz + w * 0.7)
    let t3 = Vec3::new(px - w * 0.7, h, pz + w * 0.7)
    tris.push(Triangle::new(b0, b1, t1))
    tris.push(Triangle::new(b0, t1, t0))
    tris.push(Triangle::new(b1, b2, t2))
    tris.push(Triangle::new(b1, t2, t1))
    tris.push(Triangle::new(b2, b3, t3))
    tris.push(Triangle::new(b2, t3, t2))
    tris.push(Triangle::new(b3, b0, t0))
    tris.push(Triangle::new(b3, t0, t3))
    tris.push(Triangle::new(t0, t1, t2))
    tris.push(Triangle::new(t0, t2, t3))
  }
  tris
}
