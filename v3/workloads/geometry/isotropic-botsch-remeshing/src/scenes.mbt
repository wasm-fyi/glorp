pub struct SceneMesh {
  positions : Array[Vec3]
  tris : Array[(Int, Int, Int)]
  target_len : Double
  expected_euler : Int
}

fn mid_key(a : Int, b : Int) -> UInt64 {
  if a < b {
    (a.to_uint64() << 32) | (b.to_uint64() & 0xffffffffUL)
  } else {
    (b.to_uint64() << 32) | (a.to_uint64() & 0xffffffffUL)
  }
}

/// Anisotropically warped level-2 icosphere with skinny triangles to remesh uniformly
pub fn build_warped_icosphere() -> SceneMesh {
  let phi = (1.0 + 5.0.sqrt()) * 0.5
  let raw : Array[(Double, Double, Double)] = [
    (-1.0, phi, 0.0),
    (1.0, phi, 0.0),
    (-1.0, -phi, 0.0),
    (1.0, -phi, 0.0),
    (0.0, -1.0, phi),
    (0.0, 1.0, phi),
    (0.0, -1.0, -phi),
    (0.0, 1.0, -phi),
    (phi, 0.0, -1.0),
    (phi, 0.0, 1.0),
    (-phi, 0.0, -1.0),
    (-phi, 0.0, 1.0),
  ]
  let positions : Array[Vec3] = []
  for i = 0; i < raw.length(); i = i + 1 {
    let (x, y, z) = raw[i]
    positions.push(Vec3::new(x, y, z).normalize())
  }
  let mut tris : Array[(Int, Int, Int)] = [
    (0, 11, 5),
    (0, 5, 1),
    (0, 1, 7),
    (0, 7, 10),
    (0, 10, 11),
    (1, 5, 9),
    (5, 11, 4),
    (11, 10, 2),
    (10, 7, 6),
    (7, 1, 8),
    (3, 9, 4),
    (3, 4, 2),
    (3, 2, 6),
    (3, 6, 8),
    (3, 8, 9),
    (4, 9, 5),
    (2, 4, 11),
    (6, 2, 10),
    (8, 6, 7),
    (9, 8, 1),
  ]
  for _s = 0; _s < 2; _s = _s + 1 {
    let cache : @hashmap.HashMap[UInt64, Int] = @hashmap.HashMap([])
    let next : Array[(Int, Int, Int)] = []
    fn get_mid(a : Int, b : Int) -> Int {
      let k = mid_key(a, b)
      match cache.get(k) {
        Some(idx) => idx
        None => {
          let p = positions[a].add(positions[b]).normalize()
          let idx = positions.length()
          positions.push(p)
          cache.set(k, idx)
          idx
        }
      }
    }
    for i = 0; i < tris.length(); i = i + 1 {
      let (a, b, c) = tris[i]
      let ab = get_mid(a, b)
      let bc = get_mid(b, c)
      let ca = get_mid(c, a)
      next.push((a, ab, ca))
      next.push((b, bc, ab))
      next.push((c, ca, bc))
      next.push((ab, bc, ca))
    }
    tris = next
  }

  // Apply strong non-uniform stretch + tangential twist to create poor triangle aspect ratios
  for i = 0; i < positions.length(); i = i + 1 {
    let p = positions[i]
    let r = 2.0 + 0.18 * @math.sin(3.0 * p.z)
    let sx = p.x * r * 1.45
    let sy = p.y * r * 0.72
    let sz = p.z * r * 1.15
    positions[i] = Vec3::new(sx, sy, sz)
  }

  { positions, tris, target_len: 0.72, expected_euler: 2 }
}

/// Pinched genus-1 torus with highly uneven aspect ratio quads split into triangles
pub fn build_anisotropic_torus() -> SceneMesh {
  let major = 20
  let minor = 10
  let pi2 = 6.283185307179586
  let positions : Array[Vec3] = []
  for i = 0; i < major; i = i + 1 {
    // Non-uniform parameter spacing around major loop
    let u_lin = i.to_double() / major.to_double()
    let u = pi2 * (u_lin + 0.08 * @math.sin(pi2 * u_lin * 2.0))
    for j = 0; j < minor; j = j + 1 {
      let v = pi2 * j.to_double() / minor.to_double()
      let rr = 2.3 + 0.75 * @math.cos(v)
      positions.push(
        Vec3::new(rr * @math.cos(u), rr * @math.sin(u), 0.75 * @math.sin(v)),
      )
    }
  }
  let tris : Array[(Int, Int, Int)] = []
  for i = 0; i < major; i = i + 1 {
    let i1 = (i + 1) % major
    for j = 0; j < minor; j = j + 1 {
      let j1 = (j + 1) % minor
      let a = i * minor + j
      let b = i1 * minor + j
      let c = i1 * minor + j1
      let d = i * minor + j1
      tris.push((a, b, c))
      tris.push((a, c, d))
    }
  }
  { positions, tris, target_len: 0.56, expected_euler: 0 }
}
