// ============================================================================
// Runtime 3D Convex Hull Builder, Half-Space Clipper & Exact Mass/Inertia
// ============================================================================

pub struct PolyFace {
  indices : Array[Int]
  normal : Vec3
}

pub struct ConvexPoly {
  vertices : Array[Vec3]
  faces : Array[PolyFace]
  radius : Double
}

/// Builds a canonical 3D box convex polyhedron centered at origin with half-extents.
pub fn ConvexPoly::from_box(hx : Double, hy : Double, hz : Double) -> ConvexPoly {
  let vertices : Array[Vec3] = [
    Vec3::new(-hx, -hy, -hz), // 0
    Vec3::new(hx, -hy, -hz),  // 1
    Vec3::new(hx, hy, -hz),   // 2
    Vec3::new(-hx, hy, -hz),  // 3
    Vec3::new(-hx, -hy, hz),  // 4
    Vec3::new(hx, -hy, hz),   // 5
    Vec3::new(hx, hy, hz),    // 6
    Vec3::new(-hx, hy, hz),   // 7
  ]
  let faces : Array[PolyFace] = [
    { indices: [0, 3, 2, 1], normal: Vec3::new(0.0, 0.0, -1.0) },
    { indices: [4, 5, 6, 7], normal: Vec3::new(0.0, 0.0, 1.0) },
    { indices: [0, 1, 5, 4], normal: Vec3::new(0.0, -1.0, 0.0) },
    { indices: [2, 3, 7, 6], normal: Vec3::new(0.0, 1.0, 0.0) },
    { indices: [0, 4, 7, 3], normal: Vec3::new(-1.0, 0.0, 0.0) },
    { indices: [1, 2, 6, 5], normal: Vec3::new(1.0, 0.0, 0.0) },
  ]
  let radius = (hx * hx + hy * hy + hz * hz).sqrt()
  { vertices, faces, radius }
}

/// Runtime convex hull builder from an arbitrary point cloud:
/// Constructs initial tetrahedron from extreme points, then incrementally expands
/// horizon faces (QuickHull-style conflict visibility + horizon boundary stitching).
pub fn ConvexPoly::from_points(pts : Array[Vec3]) -> ConvexPoly? {
  if pts.length() < 4 {
    return None
  }
  // Find extreme points along X
  let mut i_min = 0
  let mut i_max = 0
  for i = 1; i < pts.length(); i = i + 1 {
    if pts[i].x < pts[i_min].x {
      i_min = i
    }
    if pts[i].x > pts[i_max].x {
      i_max = i
    }
  }
  if i_min == i_max || pts[i_max].sub(pts[i_min]).norm_sq() < 1.0e-12 {
    return None
  }
  // Find point farthest from line (i_min, i_max)
  let line_dir = pts[i_max].sub(pts[i_min]).normalized()
  let mut i_third = -1
  let mut best_dist = 1.0e-9
  for i = 0; i < pts.length(); i = i + 1 {
    if i == i_min || i == i_max {
      continue
    }
    let d = pts[i].sub(pts[i_min])
    let perp = d.sub(line_dir.scale(d.dot(line_dir))).norm_sq()
    if perp > best_dist {
      best_dist = perp
      i_third = i
    }
  }
  if i_third < 0 {
    return None
  }
  let p0 = pts[i_min]
  let p1 = pts[i_max]
  let p2 = pts[i_third]
  let tri_n = p1.sub(p0).cross(p2.sub(p0)).normalized()
  // Find 4th point farthest from plane (p0, p1, p2)
  let mut i_fourth = -1
  let mut best_plane = 1.0e-7
  let mut sign_fourth = 1.0
  for i = 0; i < pts.length(); i = i + 1 {
    if i == i_min || i == i_max || i == i_third {
      continue
    }
    let signed_d = pts[i].sub(p0).dot(tri_n)
    if abs_d(signed_d) > best_plane {
      best_plane = abs_d(signed_d)
      i_fourth = i
      sign_fourth = signed_d
    }
  }
  if i_fourth < 0 {
    return None
  }

  let verts : Array[Vec3] = [p0, p1, p2, pts[i_fourth]]
  // Orient initial tetrahedron outward
  let mut tris : Array[(Int, Int, Int, Vec3)] = []
  let mk_tri = fn(a : Int, b : Int, c : Int, interior : Vec3) -> (Int, Int, Int, Vec3) {
    let va = verts[a]
    let vb = verts[b]
    let vc = verts[c]
    let mut n = vb.sub(va).cross(vc.sub(va)).normalized()
    if interior.sub(va).dot(n) > 0.0 {
      n = n.scale(-1.0)
      (a, c, b, n)
    } else {
      (a, b, c, n)
    }
  }
  let center = p0.add(p1).add(p2).add(pts[i_fourth]).scale(0.25)
  ignore(sign_fourth)
  tris.push(mk_tri(0, 1, 2, center))
  tris.push(mk_tri(0, 1, 3, center))
  tris.push(mk_tri(1, 2, 3, center))
  tris.push(mk_tri(2, 0, 3, center))

  // Incrementally insert remaining points outside the current hull
  for pid = 0; pid < pts.length(); pid = pid + 1 {
    if pid == i_min || pid == i_max || pid == i_third || pid == i_fourth {
      continue
    }
    let p = pts[pid]
    let visible : Array[Bool] = Array::make(tris.length(), false)
    let mut any_vis = false
    for ti = 0; ti < tris.length(); ti = ti + 1 {
      let (a, _b, _c, n) = tris[ti]
      if p.sub(verts[a]).dot(n) > 1.0e-7 {
        visible[ti] = true
        any_vis = true
      }
    }
    if !any_vis {
      continue
    }
    let new_vid = verts.length()
    verts.push(p)

    // Count directed edge occurrences among non-visible triangles vs visible triangles:
    // Horizon edges belong to one visible face and one non-visible face.
    let edge_count : @hashmap.HashMap[Int64, Int] = @hashmap.from_array([])
    let pack_edge = fn(u : Int, v : Int) -> Int64 {
      let lo = if u < v { u } else { v }
      let hi = if u < v { v } else { u }
      (lo.to_int64() << 32) | (hi.to_int64() & 0xffffffffL)
    }
    for ti = 0; ti < tris.length(); ti = ti + 1 {
      if visible[ti] {
        let (a, b, c, _n) = tris[ti]
        let es = [(a, b), (b, c), (c, a)]
        for k = 0; k < 3; k = k + 1 {
          let (u, v) = es[k]
          let key = pack_edge(u, v)
          let prev = edge_count.get(key).unwrap_or(0)
          edge_count.set(key, prev + 1)
        }
      }
    }
    let next_tris : Array[(Int, Int, Int, Vec3)] = []
    for ti = 0; ti < tris.length(); ti = ti + 1 {
      if !visible[ti] {
        next_tris.push(tris[ti])
        let (a, b, c, _n) = tris[ti]
        let es = [(a, b), (b, c), (c, a)]
        for k = 0; k < 3; k = k + 1 {
          let (u, v) = es[k]
          let key = pack_edge(u, v)
          if edge_count.get(key).unwrap_or(0) == 1 {
            // Horizon edge: keep orientation opposite to non-visible face (v -> u -> new_vid)
            next_tris.push(mk_tri(v, u, new_vid, center))
          }
        }
      }
    }
    tris = next_tris
  }

  let faces : Array[PolyFace] = []
  for ti = 0; ti < tris.length(); ti = ti + 1 {
    let (a, b, c, n) = tris[ti]
    faces.push({ indices: [a, b, c], normal: n })
  }
  let mut max_r2 = 0.0
  for vi = 0; vi < verts.length(); vi = vi + 1 {
    let r2 = verts[vi].sub(center).norm_sq()
    if r2 > max_r2 {
      max_r2 = r2
    }
  }
  Some({ vertices: verts, faces, radius: max_r2.sqrt() })
}

/// Clips a convex polyhedron against the half-space (x - plane_p) . plane_n <= 0.
/// Returns None if clipped away completely.
pub fn ConvexPoly::clip_halfspace(
  self : ConvexPoly,
  plane_p : Vec3,
  plane_n : Vec3,
) -> ConvexPoly? {
  let n_v = self.vertices.length()
  if n_v < 4 {
    return None
  }
  let dists : Array[Double] = Array::make(n_v, 0.0)
  let mut pos_cnt = 0
  let mut neg_cnt = 0
  let eps = 1.0e-7
  for i = 0; i < n_v; i = i + 1 {
    let d = self.vertices[i].sub(plane_p).dot(plane_n)
    dists[i] = d
    if d > eps {
      pos_cnt = pos_cnt + 1
    } else if d < -eps {
      neg_cnt = neg_cnt + 1
    }
  }
  // Entirely inside kept half-space
  if pos_cnt == 0 {
    return Some(self)
  }
  // Entirely clipped away
  if neg_cnt == 0 {
    return None
  }

  let new_verts : Array[Vec3] = []
  let vert_remap : Array[Int] = Array::make(n_v, -1)
  for i = 0; i < n_v; i = i + 1 {
    if dists[i] <= eps {
      vert_remap[i] = new_verts.length()
      new_verts.push(self.vertices[i])
    }
  }

  let edge_split : @hashmap.HashMap[Int64, Int] = @hashmap.from_array([])
  let get_or_split = fn(u : Int, v : Int) -> Int {
    let lo = if u < v { u } else { v }
    let hi = if u < v { v } else { u }
    let key = (lo.to_int64() << 32) | (hi.to_int64() & 0xffffffffL)
    match edge_split.get(key) {
      Some(idx) => idx
      None => {
        let du = dists[u]
        let dv = dists[v]
        let denom = du - dv
        let t = if abs_d(denom) > 1.0e-15 { clamp_d(du / denom, 0.0, 1.0) } else { 0.5 }
        let p = self.vertices[u].lerp(self.vertices[v], t)
        let idx = new_verts.length()
        new_verts.push(p)
        edge_split.set(key, idx)
        idx
      }
    }
  }

  let new_faces : Array[PolyFace] = []
  let cap_edges : Array[(Int, Int)] = []

  for fi = 0; fi < self.faces.length(); fi = fi + 1 {
    let face = self.faces[fi]
    let poly = face.indices
    let m = poly.length()
    if m < 3 {
      continue
    }
    let out_idx : Array[Int] = []
    let mut enter_v = -1
    let mut exit_v = -1

    for k = 0; k < m; k = k + 1 {
      let curr = poly[k]
      let next = poly[(k + 1) % m]
      let dc = dists[curr]
      let dn = dists[next]
      let c_in = dc <= eps
      let n_in = dn <= eps

      if c_in {
        out_idx.push(vert_remap[curr])
        if !n_in {
          let s = get_or_split(curr, next)
          out_idx.push(s)
          exit_v = s
        }
      } else if n_in {
        let s = get_or_split(curr, next)
        out_idx.push(s)
        enter_v = s
      }
    }

    // Deduplicate consecutive vertices
    let clean_idx : Array[Int] = []
    for k = 0; k < out_idx.length(); k = k + 1 {
      let v = out_idx[k]
      let prev = if k == 0 { out_idx[out_idx.length() - 1] } else { out_idx[k - 1] }
      if v != prev {
        clean_idx.push(v)
      }
    }
    if clean_idx.length() >= 3 {
      new_faces.push({ indices: clean_idx, normal: face.normal })
      if enter_v >= 0 && exit_v >= 0 && enter_v != exit_v {
        cap_edges.push((exit_v, enter_v))
      }
    }
  }

  // Construct cap face on clipping plane from unordered/ordered cap edges
  if cap_edges.length() >= 3 {
    let next_map : @hashmap.HashMap[Int, Int] = @hashmap.from_array([])
    for k = 0; k < cap_edges.length(); k = k + 1 {
      let (u, v) = cap_edges[k]
      next_map.set(u, v)
    }
    let start_u = cap_edges[0].0
    let cap_loop : Array[Int] = [start_u]
    let mut cur = next_map.get(start_u).unwrap_or(-1)
    let mut steps = 0
    while cur >= 0 && cur != start_u && steps < cap_edges.length() + 2 {
      cap_loop.push(cur)
      cur = next_map.get(cur).unwrap_or(-1)
      steps = steps + 1
    }
    if cap_loop.length() >= 3 {
      // Check cap winding matches plane_n outward
      let a = new_verts[cap_loop[0]]
      let b = new_verts[cap_loop[1]]
      let c = new_verts[cap_loop[2]]
      let wn = b.sub(a).cross(c.sub(a))
      if wn.dot(plane_n) < 0.0 {
        let rev : Array[Int] = []
        for k = cap_loop.length() - 1; k >= 0; k = k - 1 {
          rev.push(cap_loop[k])
        }
        new_faces.push({ indices: rev, normal: plane_n })
      } else {
        new_faces.push({ indices: cap_loop, normal: plane_n })
      }
    }
  }

  if new_faces.length() < 4 || new_verts.length() < 4 {
    return None
  }

  let mut max_r2 = 0.0
  let mut c_sum = Vec3::zero()
  for i = 0; i < new_verts.length(); i = i + 1 {
    c_sum = c_sum.add(new_verts[i])
  }
  let c_avg = c_sum.scale(1.0 / new_verts.length().to_double())
  for i = 0; i < new_verts.length(); i = i + 1 {
    let r2 = new_verts[i].sub(c_avg).norm_sq()
    if r2 > max_r2 {
      max_r2 = r2
    }
  }

  Some({ vertices: new_verts, faces: new_faces, radius: max_r2.sqrt() })
}

pub struct MassProperties {
  volume : Double
  centroid : Vec3
  inertia_local : Mat3
}

/// Computes exact volume, centroid, and 3x3 inertia tensor about the centroid
/// using tetrahedral divergence integration over triangulated faces (density = 1.0).
pub fn ConvexPoly::compute_mass_properties(self : ConvexPoly, density : Double) -> MassProperties? {
  if self.faces.length() < 4 || self.vertices.length() < 4 {
    return None
  }
  // Use average vertex as reference origin to minimize cancellation
  let mut ref_p = Vec3::zero()
  for i = 0; i < self.vertices.length(); i = i + 1 {
    ref_p = ref_p.add(self.vertices[i])
  }
  ref_p = ref_p.scale(1.0 / self.vertices.length().to_double())

  let mut vol6 = 0.0
  let mut com_num = Vec3::zero()
  // Second moments about ref_p: int x_i x_j dV
  let mut m_xx = 0.0
  let mut m_yy = 0.0
  let mut m_zz = 0.0
  let mut m_xy = 0.0
  let mut m_xz = 0.0
  let mut m_yz = 0.0

  for fi = 0; fi < self.faces.length(); fi = fi + 1 {
    let idx = self.faces[fi].indices
    if idx.length() < 3 {
      continue
    }
    let a = self.vertices[idx[0]].sub(ref_p)
    for k = 1; k < idx.length() - 1; k = k + 1 {
      let b = self.vertices[idx[k]].sub(ref_p)
      let c = self.vertices[idx[k + 1]].sub(ref_p)
      let dv6 = a.dot(b.cross(c))
      vol6 = vol6 + dv6
      com_num = com_num.add(a.add(b).add(c).scale(dv6))

      let tet_sum = fn(u : Double, v : Double, w : Double) -> Double {
        u * u + v * v + w * w + u * v + u * w + v * w
      }
      let tet_cross = fn(
        u1 : Double,
        v1 : Double,
        w1 : Double,
        u2 : Double,
        v2 : Double,
        w2 : Double,
      ) -> Double {
        2.0 * (u1 * u2 + v1 * v2 + w1 * w2) +
        u1 * v2 +
        v1 * u2 +
        u1 * w2 +
        w1 * u2 +
        v1 * w2 +
        w1 * v2
      }
      m_xx = m_xx + dv6 * tet_sum(a.x, b.x, c.x)
      m_yy = m_yy + dv6 * tet_sum(a.y, b.y, c.y)
      m_zz = m_zz + dv6 * tet_sum(a.z, b.z, c.z)
      m_xy = m_xy + dv6 * tet_cross(a.x, b.x, c.x, a.y, b.y, c.y)
      m_xz = m_xz + dv6 * tet_cross(a.x, b.x, c.x, a.z, b.z, c.z)
      m_yz = m_yz + dv6 * tet_cross(a.y, b.y, c.y, a.z, b.z, c.z)
    }
  }

  let vol = vol6 / 6.0
  if vol <= 1.0e-7 {
    return None
  }
  let local_cm = com_num.scale(1.0 / (4.0 * vol6))
  let centroid = ref_p.add(local_cm)
  let mass = vol * density

  // Shift second moments to centroid via parallel axis theorem
  let s_xx = density * m_xx / 60.0 - mass * local_cm.x * local_cm.x
  let s_yy = density * m_yy / 60.0 - mass * local_cm.y * local_cm.y
  let s_zz = density * m_zz / 60.0 - mass * local_cm.z * local_cm.z
  let s_xy = density * m_xy / 120.0 - mass * local_cm.x * local_cm.y
  let s_xz = density * m_xz / 120.0 - mass * local_cm.x * local_cm.z
  let s_yz = density * m_yz / 120.0 - mass * local_cm.y * local_cm.z

  let ixx = max_d(s_yy + s_zz, mass * 1.0e-4)
  let iyy = max_d(s_xx + s_zz, mass * 1.0e-4)
  let izz = max_d(s_xx + s_yy, mass * 1.0e-4)
  let inertia_local : Mat3 = {
    m00: ixx,
    m01: -s_xy,
    m02: -s_xz,
    m10: -s_xy,
    m11: iyy,
    m12: -s_yz,
    m20: -s_xz,
    m21: -s_yz,
    m22: izz,
  }
  Some({ volume: vol, centroid, inertia_local })
}

/// Recenters vertices so local origin equals exact centroid.
pub fn ConvexPoly::recenter(self : ConvexPoly, centroid : Vec3) -> ConvexPoly {
  let verts : Array[Vec3] = []
  let mut max_r2 = 0.0
  for i = 0; i < self.vertices.length(); i = i + 1 {
    let p = self.vertices[i].sub(centroid)
    let r2 = p.norm_sq()
    if r2 > max_r2 {
      max_r2 = r2
    }
    verts.push(p)
  }
  { vertices: verts, faces: self.faces, radius: max_r2.sqrt() }
}
