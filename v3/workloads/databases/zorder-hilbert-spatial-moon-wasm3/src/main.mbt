fn splitmix64(state : UInt64) -> UInt64 {
  let mut z = state + 0x9e3779b97f4a7c15UL
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

priv struct SpatialPoint2D {
  key : UInt64
  x : UInt
  y : UInt
  id : UInt
}

priv struct SpatialPoint3D {
  key : UInt64
  x : UInt
  y : UInt
  z : UInt
  id : UInt
}

fn lower_bound_2d(pts : Array[SpatialPoint2D], target : UInt64) -> Int {
  let mut lo = 0
  let mut hi = pts.length()
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    if pts[mid].key < target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

fn lower_bound_3d(pts : Array[SpatialPoint3D], target : UInt64) -> Int {
  let mut lo = 0
  let mut hi = pts.length()
  while lo < hi {
    let mid = lo + ((hi - lo) >> 1)
    if pts[mid].key < target {
      lo = mid + 1
    } else {
      hi = mid
    }
  }
  lo
}

fn query_2d_intervals(
  pts : Array[SpatialPoint2D],
  intervals : Array[CurveInterval],
  box : Box2D
) -> (Int, UInt64) {
  let mut cnt = 0
  let mut xor_ids = 0UL
  for iv in intervals {
    let mut idx = lower_bound_2d(pts, iv.lo)
    while idx < pts.length() && pts[idx].key <= iv.hi {
      let p = pts[idx]
      if box.contains(p.x, p.y) {
        cnt += 1
        xor_ids = xor_ids ^ (p.id.to_uint64() * 0x9E3779B97F4A7C15UL)
      }
      idx += 1
    }
  }
  (cnt, xor_ids)
}

fn query_2d_bigmin(pts : Array[SpatialPoint2D], box : Box2D) -> (Int, UInt64) {
  let zmin = morton2d_encode(box.min_x, box.min_y)
  let zmax = morton2d_encode(box.max_x, box.max_y)
  let mut cnt = 0
  let mut xor_ids = 0UL
  let mut idx = lower_bound_2d(pts, zmin)
  while idx < pts.length() && pts[idx].key <= zmax {
    let p = pts[idx]
    if box.contains(p.x, p.y) {
      cnt += 1
      xor_ids = xor_ids ^ (p.id.to_uint64() * 0x9E3779B97F4A7C15UL)
      idx += 1
    } else {
      let next_z = morton_bigmin_nd(p.key, zmin, zmax, 2, 32)
      if next_z <= p.key || next_z > zmax {
        break
      }
      idx = lower_bound_2d(pts, next_z)
    }
  }
  (cnt, xor_ids)
}

fn query_3d_intervals(
  pts : Array[SpatialPoint3D],
  intervals : Array[CurveInterval],
  box : Box3D
) -> (Int, UInt64) {
  let mut cnt = 0
  let mut xor_ids = 0UL
  for iv in intervals {
    let mut idx = lower_bound_3d(pts, iv.lo)
    while idx < pts.length() && pts[idx].key <= iv.hi {
      let p = pts[idx]
      if box.contains(p.x, p.y, p.z) {
        cnt += 1
        xor_ids = xor_ids ^ (p.id.to_uint64() * 0xBF58476D1CE4E5B9UL)
      }
      idx += 1
    }
  }
  (cnt, xor_ids)
}

pub fn benchmark() -> UInt64 {
  let mut rng = 0x42424242DEADBEEFUL
  let mut h = 14695981039346656037UL

  // 1. Round-trip verification of 2D/3D Morton & Hilbert bijections
  for i = 0; i < 128; i = i + 1 {
    rng = splitmix64(rng)
    let x2 = (rng & 0xFFFFUL).to_uint()
    let y2 = ((rng >> 16) & 0xFFFFUL).to_uint()
    let m2 = morton2d_encode(x2, y2)
    let (dx2, dy2) = morton2d_decode(m2)
    let h2 = hilbert2d_encode(16, x2, y2)
    let (hx2, hy2) = hilbert2d_decode(16, h2)
    if dx2 != x2 || dy2 != y2 || hx2 != x2 || hy2 != y2 {
      h = h ^ 0xDEAD0001UL
    }

    let x3 = ((rng >> 32) & 0x3FFUL).to_uint()
    let y3 = ((rng >> 42) & 0x3FFUL).to_uint()
    let z3 = ((rng >> 52) & 0x3FFUL).to_uint()
    let m3 = morton3d_encode(x3, y3, z3)
    let (dx3, dy3, dz3) = morton3d_decode(m3)
    let h3 = hilbert3d_encode(10, x3, y3, z3)
    let (hx3, hy3, hz3) = hilbert3d_decode(10, h3)
    if dx3 != x3 || dy3 != y3 || dz3 != z3 || hx3 != x3 || hy3 != y3 || hz3 != z3 {
      h = h ^ 0xDEAD0002UL
    }
    h = fnv1a_u64(h, m2 ^ h2 ^ m3 ^ h3)
  }

  // 2. Build 2D Spatial Indexes (2,048 points in 16-bit space [0..65535]^2)
  let pts2d_z : Array[SpatialPoint2D] = []
  let pts2d_h : Array[SpatialPoint2D] = []
  for id = 0U; id < 2048U; id = id + 1U {
    rng = splitmix64(rng)
    let x = (rng & 0xFFFFUL).to_uint()
    let y = ((rng >> 16) & 0xFFFFUL).to_uint()
    pts2d_z.push({ key: morton2d_encode(x, y), x, y, id })
    pts2d_h.push({ key: hilbert2d_encode(16, x, y), x, y, id })
  }
  pts2d_z.sort_by(fn(a, b) { if a.key < b.key { -1 } else if a.key > b.key { 1 } else { 0 } })
  pts2d_h.sort_by(fn(a, b) { if a.key < b.key { -1 } else if a.key > b.key { 1 } else { 0 } })

  // Evaluate 24 2D bounding-box queries across Z-order BIGMIN, Z-order intervals, and Hilbert intervals
  for q = 0; q < 24; q = q + 1 {
    rng = splitmix64(rng)
    let x0 = (rng & 0x7FFFUL).to_uint()
    let y0 = ((rng >> 16) & 0x7FFFUL).to_uint()
    let w = 2000U + ((rng >> 32) & 0x3FFFUL).to_uint()
    let ht = 2000U + ((rng >> 46) & 0x3FFFUL).to_uint()
    let box : Box2D = { min_x: x0, min_y: y0, max_x: x0 + w, max_y: y0 + ht }

    let z_ivs = decompose_box2d(box, 16, false, 16)
    let h_ivs = decompose_box2d(box, 16, true, 16)

    let (cz1, xz1) = query_2d_intervals(pts2d_z, z_ivs, box)
    let (cz2, xz2) = query_2d_bigmin(pts2d_z, box)
    let (ch1, xh1) = query_2d_intervals(pts2d_h, h_ivs, box)

    if cz1 != cz2 || cz1 != ch1 || xz1 != xz2 || xz1 != xh1 {
      h = h ^ (0xBAD20000UL + q.to_uint64())
    }
    h = fnv1a_u64(h, cz1.to_uint64())
    h = fnv1a_u64(h, xz1)
    h = fnv1a_u64(h, z_ivs.length().to_uint64() + (h_ivs.length().to_uint64() << 8))
  }

  // 3. Build 3D Spatial Indexes (1,536 points in 10-bit space [0..1023]^3)
  let pts3d_z : Array[SpatialPoint3D] = []
  let pts3d_h : Array[SpatialPoint3D] = []
  for id = 0U; id < 1536U; id = id + 1U {
    rng = splitmix64(rng)
    let x = (rng & 0x3FFUL).to_uint()
    let y = ((rng >> 10) & 0x3FFUL).to_uint()
    let z = ((rng >> 20) & 0x3FFUL).to_uint()
    pts3d_z.push({ key: morton3d_encode(x, y, z), x, y, z, id })
    pts3d_h.push({ key: hilbert3d_encode(10, x, y, z), x, y, z, id })
  }
  pts3d_z.sort_by(fn(a, b) { if a.key < b.key { -1 } else if a.key > b.key { 1 } else { 0 } })
  pts3d_h.sort_by(fn(a, b) { if a.key < b.key { -1 } else if a.key > b.key { 1 } else { 0 } })

  for q = 0; q < 16; q = q + 1 {
    rng = splitmix64(rng)
    let x0 = (rng & 0x1FFUL).to_uint()
    let y0 = ((rng >> 10) & 0x1FFUL).to_uint()
    let z0 = ((rng >> 20) & 0x1FFUL).to_uint()
    let box : Box3D = {
      min_x: x0,
      min_y: y0,
      min_z: z0,
      max_x: x0 + 180U,
      max_y: y0 + 180U,
      max_z: z0 + 180U,
    }
    let z_ivs = decompose_box3d(box, 10, false, 24)
    let h_ivs = decompose_box3d(box, 10, true, 24)
    let (cz, xz) = query_3d_intervals(pts3d_z, z_ivs, box)
    let (ch, xh) = query_3d_intervals(pts3d_h, h_ivs, box)
    if cz != ch || xz != xh {
      h = h ^ (0xBAD30000UL + q.to_uint64())
    }
    h = fnv1a_u64(h, cz.to_uint64())
    h = fnv1a_u64(h, xz)
  }

  h
}
