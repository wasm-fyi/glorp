pub struct MeshSpec {
  positions : Array[Vec3]
  tris : Array[(Int, Int, Int)]
  expected_euler : Int
  closed : Bool
}

pub fn build_icosahedron() -> MeshSpec {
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
    positions.push(Vec3::new(x, y, z).normalize().scale(1.5))
  }
  let tris : Array[(Int, Int, Int)] = [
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
  { positions, tris, expected_euler: 2, closed: true }
}

pub fn build_torus_cage() -> MeshSpec {
  let major = 8
  let minor = 4
  let pi2 = 6.283185307179586
  let positions : Array[Vec3] = []
  for i = 0; i < major; i = i + 1 {
    let u = pi2 * i.to_double() / major.to_double()
    for j = 0; j < minor; j = j + 1 {
      let v = pi2 * j.to_double() / minor.to_double()
      let rr = 2.0 + 0.75 * @math.cos(v)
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
  { positions, tris, expected_euler: 0, closed: true }
}

pub fn build_open_saddle_patch() -> MeshSpec {
  let nx = 4
  let ny = 4
  let positions : Array[Vec3] = []
  for j = 0; j < ny; j = j + 1 {
    let y = j.to_double() - 1.5
    for i = 0; i < nx; i = i + 1 {
      let x = i.to_double() - 1.5
      let z = 0.25 * (x * x - y * y)
      positions.push(Vec3::new(x, y, z))
    }
  }
  let tris : Array[(Int, Int, Int)] = []
  for j = 0; j < ny - 1; j = j + 1 {
    for i = 0; i < nx - 1; i = i + 1 {
      let a = j * nx + i
      let b = j * nx + i + 1
      let c = (j + 1) * nx + i + 1
      let d = (j + 1) * nx + i
      tris.push((a, b, c))
      tris.push((a, c, d))
    }
  }
  { positions, tris, expected_euler: 1, closed: false }
}

pub fn build_open_sleeve() -> MeshSpec {
  let seg = 8
  let rings = 3
  let pi2 = 6.283185307179586
  let positions : Array[Vec3] = []
  for r = 0; r < rings; r = r + 1 {
    let z = (r - 1).to_double() * 1.2
    let rad = if r == 1 { 0.85 } else { 1.3 }
    for s = 0; s < seg; s = s + 1 {
      let a = pi2 * s.to_double() / seg.to_double()
      positions.push(Vec3::new(rad * @math.cos(a), rad * @math.sin(a), z))
    }
  }
  let tris : Array[(Int, Int, Int)] = []
  for r = 0; r < rings - 1; r = r + 1 {
    for s = 0; s < seg; s = s + 1 {
      let s1 = (s + 1) % seg
      let a = r * seg + s
      let b = r * seg + s1
      let c = (r + 1) * seg + s1
      let d = (r + 1) * seg + s
      tris.push((a, b, c))
      tris.push((a, c, d))
    }
  }
  { positions, tris, expected_euler: 0, closed: false }
}
