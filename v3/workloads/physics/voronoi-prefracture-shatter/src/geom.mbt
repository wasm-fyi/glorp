// ============================================================================
// 3D Geometry, Convex Polyhedral Boolean Clipping & Voronoi Cell Builder
// ============================================================================

pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn abs_d(x : Double) -> Double {
  if x < 0.0 {
    -x
  } else {
    x
  }
}

pub fn min_d(a : Double, b : Double) -> Double {
  if a < b {
    a
  } else {
    b
  }
}

pub fn max_d(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}

pub fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo {
    lo
  } else if x > hi {
    hi
  } else {
    x
  }
}

pub fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
}

pub fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

pub fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

pub fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

pub fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

pub fn Vec3::norm_sq(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

pub fn Vec3::norm(self : Vec3) -> Double {
  self.norm_sq().sqrt()
}

pub fn Vec3::normalized(self : Vec3) -> Vec3 {
  let n = self.norm()
  if n > 1.0e-14 {
    self.scale(1.0 / n)
  } else {
    { x: 0.0, y: 1.0, z: 0.0 }
  }
}

pub fn Vec3::lerp(self : Vec3, o : Vec3, t : Double) -> Vec3 {
  let s = 1.0 - t
  { x: self.x * s + o.x * t, y: self.y * s + o.y * t, z: self.z * s + o.z * t }
}

pub struct SplitMix64 {
  mut state : UInt64
}

pub fn SplitMix64::new(seed : UInt64) -> SplitMix64 {
  { state: seed }
}

pub fn SplitMix64::next_u64(self : SplitMix64) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn SplitMix64::next_f01(self : SplitMix64) -> Double {
  (self.next_u64() >> 11).to_double() * (1.0 / 9007199254740992.0)
}

pub fn SplitMix64::next_range(self : SplitMix64, lo : Double, hi : Double) -> Double {
  lo + (hi - lo) * self.next_f01()
}

pub struct PolyFace {
  indices : Array[Int]
  normal : Vec3
  neighbor_tag : Int // -1 = exterior boundary, >=0 = Voronoi neighbor shard id
}

pub struct ConvexCell {
  vertices : Array[Vec3]
  faces : Array[PolyFace]
  radius : Double
}

/// Builds a box convex polyhedron centered at `center` with half-extents.
pub fn ConvexCell::box_at(center : Vec3, hx : Double, hy : Double, hz : Double) -> ConvexCell {
  let vertices : Array[Vec3] = [
    center.add(Vec3::new(-hx, -hy, -hz)),
    center.add(Vec3::new(hx, -hy, -hz)),
    center.add(Vec3::new(hx, hy, -hz)),
    center.add(Vec3::new(-hx, hy, -hz)),
    center.add(Vec3::new(-hx, -hy, hz)),
    center.add(Vec3::new(hx, -hy, hz)),
    center.add(Vec3::new(hx, hy, hz)),
    center.add(Vec3::new(-hx, hy, hz)),
  ]
  let faces : Array[PolyFace] = [
    { indices: [0, 3, 2, 1], normal: Vec3::new(0.0, 0.0, -1.0), neighbor_tag: -1 },
    { indices: [4, 5, 6, 7], normal: Vec3::new(0.0, 0.0, 1.0), neighbor_tag: -1 },
    { indices: [0, 1, 5, 4], normal: Vec3::new(0.0, -1.0, 0.0), neighbor_tag: -1 },
    { indices: [2, 3, 7, 6], normal: Vec3::new(0.0, 1.0, 0.0), neighbor_tag: -1 },
    { indices: [0, 4, 7, 3], normal: Vec3::new(-1.0, 0.0, 0.0), neighbor_tag: -1 },
    { indices: [1, 2, 6, 5], normal: Vec3::new(1.0, 0.0, 0.0), neighbor_tag: -1 },
  ]
  { vertices, faces, radius: (hx * hx + hy * hy + hz * hz).sqrt() }
}

/// Builds an N-sided polygonal prism (pillar) centered at `center` with radius `r` and half-height `hy`.
pub fn ConvexCell::prism_at(center : Vec3, sides : Int, r : Double, hy : Double) -> ConvexCell {
  let vertices : Array[Vec3] = []
  let two_pi = 6.283185307179586
  for k = 0; k < sides; k = k + 1 {
    let ang = two_pi * k.to_double() / sides.to_double()
    let px = r * @math.cos(ang)
    let pz = r * @math.sin(ang)
    vertices.push(center.add(Vec3::new(px, -hy, pz)))
  }
  for k = 0; k < sides; k = k + 1 {
    let ang = two_pi * k.to_double() / sides.to_double()
    let px = r * @math.cos(ang)
    let pz = r * @math.sin(ang)
    vertices.push(center.add(Vec3::new(px, hy, pz)))
  }

  let faces : Array[PolyFace] = []
  // Bottom cap (y = -hy, outward normal -Y)
  let bot_idx : Array[Int] = []
  for k = 0; k < sides; k = k + 1 {
    bot_idx.push(k)
  }
  faces.push({ indices: bot_idx, normal: Vec3::new(0.0, -1.0, 0.0), neighbor_tag: -1 })

  // Top cap (y = +hy, outward normal +Y)
  let top_idx : Array[Int] = []
  for k = sides - 1; k >= 0; k = k - 1 {
    top_idx.push(sides + k)
  }
  faces.push({ indices: top_idx, normal: Vec3::new(0.0, 1.0, 0.0), neighbor_tag: -1 })

  // Side quads
  for k = 0; k < sides; k = k + 1 {
    let kn = (k + 1) % sides
    let b0 = k
    let b1 = kn
    let t1 = sides + kn
    let t0 = sides + k
    let n = vertices[t0].sub(vertices[b0]).cross(vertices[b1].sub(vertices[b0])).normalized()
    faces.push({ indices: [b0, t0, t1, b1], normal: n, neighbor_tag: -1 })
  }
  { vertices, faces, radius: (r * r + hy * hy).sqrt() }
}

/// Half-space boolean intersection: keeps (x - plane_p) . plane_n <= 0,
/// tagging any newly generated cap facet with `tag`.
pub fn ConvexCell::clip_halfspace_tagged(
  self : ConvexCell,
  plane_p : Vec3,
  plane_n : Vec3,
  tag : Int,
) -> ConvexCell? {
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
  if pos_cnt == 0 {
    return Some(self)
  }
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
      let c_in = dists[curr] <= eps
      let n_in = dists[next] <= eps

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

    let clean_idx : Array[Int] = []
    for k = 0; k < out_idx.length(); k = k + 1 {
      let v = out_idx[k]
      let prev = if k == 0 { out_idx[out_idx.length() - 1] } else { out_idx[k - 1] }
      if v != prev {
        clean_idx.push(v)
      }
    }
    if clean_idx.length() >= 3 {
      new_faces.push({
        indices: clean_idx,
        normal: face.normal,
        neighbor_tag: face.neighbor_tag,
      })
      if enter_v >= 0 && exit_v >= 0 && enter_v != exit_v {
        cap_edges.push((exit_v, enter_v))
      }
    }
  }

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
      let a = new_verts[cap_loop[0]]
      let b = new_verts[cap_loop[1]]
      let c = new_verts[cap_loop[2]]
      if b.sub(a).cross(c.sub(a)).dot(plane_n) < 0.0 {
        let rev : Array[Int] = []
        for k = cap_loop.length() - 1; k >= 0; k = k - 1 {
          rev.push(cap_loop[k])
        }
        new_faces.push({ indices: rev, normal: plane_n, neighbor_tag: tag })
      } else {
        new_faces.push({ indices: cap_loop, normal: plane_n, neighbor_tag: tag })
      }
    }
  }

  if new_faces.length() < 4 || new_verts.length() < 4 {
    return None
  }

  let mut c_sum = Vec3::zero()
  for i = 0; i < new_verts.length(); i = i + 1 {
    c_sum = c_sum.add(new_verts[i])
  }
  let c_avg = c_sum.scale(1.0 / new_verts.length().to_double())
  let mut max_r2 = 0.0
  for i = 0; i < new_verts.length(); i = i + 1 {
    let r2 = new_verts[i].sub(c_avg).norm_sq()
    if r2 > max_r2 {
      max_r2 = r2
    }
  }
  Some({ vertices: new_verts, faces: new_faces, radius: max_r2.sqrt() })
}

pub fn ConvexCell::face_area_and_center(self : ConvexCell, fi : Int) -> (Double, Vec3) {
  let idx = self.faces[fi].indices
  if idx.length() < 3 {
    return (0.0, Vec3::zero())
  }
  let a = self.vertices[idx[0]]
  let mut area_sum = 0.0
  let mut ctr_sum = Vec3::zero()
  for k = 1; k < idx.length() - 1; k = k + 1 {
    let b = self.vertices[idx[k]]
    let c = self.vertices[idx[k + 1]]
    let tri_area = 0.5 * b.sub(a).cross(c.sub(a)).norm()
    let tri_ctr = a.add(b).add(c).scale(1.0 / 3.0)
    area_sum = area_sum + tri_area
    ctr_sum = ctr_sum.add(tri_ctr.scale(tri_area))
  }
  if area_sum > 1.0e-12 {
    (area_sum, ctr_sum.scale(1.0 / area_sum))
  } else {
    (0.0, a)
  }
}

pub fn ConvexCell::volume_and_centroid(self : ConvexCell) -> (Double, Vec3) {
  if self.faces.length() < 4 || self.vertices.length() < 4 {
    return (0.0, Vec3::zero())
  }
  let mut ref_p = Vec3::zero()
  for i = 0; i < self.vertices.length(); i = i + 1 {
    ref_p = ref_p.add(self.vertices[i])
  }
  ref_p = ref_p.scale(1.0 / self.vertices.length().to_double())

  let mut vol6 = 0.0
  let mut com_num = Vec3::zero()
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
    }
  }
  let vol = vol6 / 6.0
  if vol <= 1.0e-9 {
    (0.0, ref_p)
  } else {
    (vol, ref_p.add(com_num.scale(1.0 / (4.0 * vol6))))
  }
}
