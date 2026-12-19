pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub fn vec3(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

pub fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

pub fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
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

pub fn Vec3::len2(self : Vec3) -> Double {
  self.x * self.x + self.y * self.y + self.z * self.z
}

pub fn Vec3::len(self : Vec3) -> Double {
  self.len2().sqrt()
}

pub struct SoupTri {
  a : Vec3
  b : Vec3
  c : Vec3
}

/// Build a closed watertight voxel-surface grid shell (union of boxes) and
/// corrupt it into a realistic CAD triangle soup with holes, T-junctions,
/// degenerate slivers, inverted windings, and un-welded jittered vertices.
pub fn build_corrupted_cad_soup(
  nx : Int,
  ny : Int,
  nz : Int,
  carve_pocket : Bool,
  seed : UInt64,
) -> Array[SoupTri] {
  // Occupancy grid (with 1-cell air padding)
  let sx = nx + 2
  let sy = ny + 2
  let sz = nz + 2
  let occ : Array[Bool] = Array::make(sx * sy * sz, false)
  let idx = fn(x : Int, y : Int, z : Int) -> Int { (z * sy + y) * sx + x }

  for z = 1; z <= nz; z = z + 1 {
    for y = 1; y <= ny; y = y + 1 {
      for x = 1; x <= nx; x = x + 1 {
        let mut solid = true
        // Stepped L-cutout on upper-right region
        if x > nx / 2 + 1 && z > nz / 2 + 1 {
          solid = false
        }
        // Optional recessed pocket on front face
        if carve_pocket && x >= 2 && x <= nx - 1 && y >= 2 && y <= ny - 1 &&
          z == nz {
          solid = false
        }
        occ[idx(x, y, z)] = solid
      }
    }
  }

  // Extract boundary quad faces as CCW triangle pairs
  let base_tris : Array[SoupTri] = []
  let dx = 2.0
  let dy = 1.6
  let dz = 1.8
  let pt = fn(ix : Int, iy : Int, iz : Int) -> Vec3 {
    vec3(ix.to_double() * dx, iy.to_double() * dy, iz.to_double() * dz)
  }

  for z = 1; z <= nz; z = z + 1 {
    for y = 1; y <= ny; y = y + 1 {
      for x = 1; x <= nx; x = x + 1 {
        if !occ[idx(x, y, z)] {
          continue
        }
        // -X face
        if !occ[idx(x - 1, y, z)] {
          let p0 = pt(x, y, z)
          let p1 = pt(x, y, z + 1)
          let p2 = pt(x, y + 1, z + 1)
          let p3 = pt(x, y + 1, z)
          base_tris.push({ a: p0, b: p1, c: p2 })
          base_tris.push({ a: p0, b: p2, c: p3 })
        }
        // +X face
        if !occ[idx(x + 1, y, z)] {
          let p0 = pt(x + 1, y, z)
          let p1 = pt(x + 1, y + 1, z)
          let p2 = pt(x + 1, y + 1, z + 1)
          let p3 = pt(x + 1, y, z + 1)
          base_tris.push({ a: p0, b: p1, c: p2 })
          base_tris.push({ a: p0, b: p2, c: p3 })
        }
        // -Y face
        if !occ[idx(x, y - 1, z)] {
          let p0 = pt(x, y, z)
          let p1 = pt(x + 1, y, z)
          let p2 = pt(x + 1, y, z + 1)
          let p3 = pt(x, y, z + 1)
          base_tris.push({ a: p0, b: p1, c: p2 })
          base_tris.push({ a: p0, b: p2, c: p3 })
        }
        // +Y face
        if !occ[idx(x, y + 1, z)] {
          let p0 = pt(x, y + 1, z)
          let p1 = pt(x, y + 1, z + 1)
          let p2 = pt(x + 1, y + 1, z + 1)
          let p3 = pt(x + 1, y + 1, z)
          base_tris.push({ a: p0, b: p1, c: p2 })
          base_tris.push({ a: p0, b: p2, c: p3 })
        }
        // -Z face
        if !occ[idx(x, y, z - 1)] {
          let p0 = pt(x, y, z)
          let p1 = pt(x, y + 1, z)
          let p2 = pt(x + 1, y + 1, z)
          let p3 = pt(x + 1, y, z)
          base_tris.push({ a: p0, b: p1, c: p2 })
          base_tris.push({ a: p0, b: p2, c: p3 })
        }
        // +Z face
        if !occ[idx(x, y, z + 1)] {
          let p0 = pt(x, y, z + 1)
          let p1 = pt(x + 1, y, z + 1)
          let p2 = pt(x + 1, y + 1, z + 1)
          let p3 = pt(x, y + 1, z + 1)
          base_tris.push({ a: p0, b: p1, c: p2 })
          base_tris.push({ a: p0, b: p2, c: p3 })
        }
      }
    }
  }

  // Corrupt:
  // 1) Drop 2 non-adjacent boundary patches to form clean planar/curved holes
  // 2) Split 2 triangles along an edge without splitting neighbor -> T-junctions!
  // 3) Insert degenerate zero-area slivers
  // 4) Flip ~35% of face windings and jitter vertices by 1e-7
  let hole_idx1 = base_tris.length() / 5
  let hole_idx2 = (base_tris.length() * 3) / 5
  let tjun_idx1 = base_tris.length() / 3
  let tjun_idx2 = (base_tris.length() * 4) / 5

  let soup : Array[SoupTri] = []
  let mut rng = seed
  let next_jitter = fn() -> Double {
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    let u = ((rng >> 40).to_int() & 0xffff).to_double() / 65535.0
    (u - 0.5) * 2.0e-7
  }

  for i = 0; i < base_tris.length(); i = i + 1 {
    if i == hole_idx1 || i == hole_idx1 + 1 || i == hole_idx2 ||
      i == hole_idx2 + 1 {
      continue
    }
    let t = base_tris[i]
    if i == tjun_idx1 || i == tjun_idx2 {
      // Split edge (a, b) at midpoint without splitting neighbor -> T-junction!
      let m = t.a.add(t.b).scale(0.5)
      soup.push({ a: t.a, b: m, c: t.c })
      soup.push({ a: m, b: t.b, c: t.c })
      continue
    }
    let a = vec3(t.a.x + next_jitter(), t.a.y + next_jitter(), t.a.z + next_jitter())
    let b = vec3(t.b.x + next_jitter(), t.b.y + next_jitter(), t.b.z + next_jitter())
    let c = vec3(t.c.x + next_jitter(), t.c.y + next_jitter(), t.c.z + next_jitter())
    rng = rng * 6364136223846793005UL + 1442695040888963407UL
    if ((rng >> 32) & 3UL) == 0UL {
      // Invert winding
      soup.push({ a, b: c, c: b })
    } else {
      soup.push({ a, b, c })
    }
  }

  // Inject degenerate zero-area slivers
  if base_tris.length() > 2 {
    let t0 = base_tris[0]
    soup.push({ a: t0.a, b: t0.a, c: t0.b })
    let mid = t0.a.add(t0.b).scale(0.5)
    soup.push({ a: t0.a, b: mid, c: t0.b })
  }
  soup
}
