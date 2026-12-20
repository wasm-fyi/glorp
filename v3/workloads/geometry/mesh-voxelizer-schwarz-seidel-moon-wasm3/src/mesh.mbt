pub struct Vec3 {
  x : Double
  y : Double
  z : Double
}

pub struct TriMesh {
  verts : Array[Vec3]
  tris : Array[Int] // flat triples (v0, v1, v2)
}

let pi : Double = 3.14159265358979323846

fn sin_approx(x_in : Double) -> Double {
  let two_pi = 2.0 * pi
  let mut x = x_in
  while x > pi { x = x - two_pi }
  while x < -pi { x = x + two_pi }
  let x2 = x * x
  x * (1.0 - x2 * (1.0 / 6.0 - x2 * (1.0 / 120.0 - x2 * (1.0 / 5040.0 - x2 * (1.0 / 362880.0)))))
}

fn cos_approx(x_in : Double) -> Double {
  sin_approx(x_in + pi * 0.5)
}

fn normalize_v3(v : Vec3) -> Vec3 {
  let l = (v.x * v.x + v.y * v.y + v.z * v.z).sqrt()
  if l > 1.0e-12 {
    { x: v.x / l, y: v.y / l, z: v.z / l }
  } else {
    { x: 0.0, y: 0.0, z: 1.0 }
  }
}

pub fn build_icosphere(cx : Double, cy : Double, cz : Double, radius : Double, subdiv : Int) -> TriMesh {
  let t = (1.0 + 5.0.sqrt()) * 0.5
  let raw_verts : Array[Vec3] = [
    normalize_v3({ x: -1.0, y:  t,   z: 0.0 }),
    normalize_v3({ x:  1.0, y:  t,   z: 0.0 }),
    normalize_v3({ x: -1.0, y: -t,   z: 0.0 }),
    normalize_v3({ x:  1.0, y: -t,   z: 0.0 }),
    normalize_v3({ x: 0.0,  y: -1.0, z:  t }),
    normalize_v3({ x: 0.0,  y:  1.0, z:  t }),
    normalize_v3({ x: 0.0,  y: -1.0, z: -t }),
    normalize_v3({ x: 0.0,  y:  1.0, z: -t }),
    normalize_v3({ x:  t,   y: 0.0,  z: -1.0 }),
    normalize_v3({ x:  t,   y: 0.0,  z:  1.0 }),
    normalize_v3({ x: -t,   y: 0.0,  z: -1.0 }),
    normalize_v3({ x: -t,   y: 0.0,  z:  1.0 }),
  ]

  let mut faces : Array[Int] = [
    0, 11, 5,   0, 5, 1,    0, 1, 7,    0, 7, 10,   0, 10, 11,
    1, 5, 9,    5, 11, 4,   11, 10, 2,  10, 7, 6,   7, 1, 8,
    3, 9, 4,    3, 4, 2,    3, 2, 6,    3, 6, 8,    3, 8, 9,
    4, 9, 5,    2, 4, 11,   6, 2, 10,   8, 6, 7,    9, 8, 1,
  ]

  let verts = raw_verts
  for _s = 0; _s < subdiv; _s = _s + 1 {
    let mid_cache : Map[UInt64, Int] = Map([], capacity=512)
    let next_faces : Array[Int] = []
    let nf = faces.length() / 3
    let get_mid = fn(a : Int, b : Int) -> Int {
      let lo = if a < b { a } else { b }
      let hi = if a < b { b } else { a }
      let key = (lo.to_uint64() << 32) | hi.to_uint64()
      match mid_cache.get(key) {
        Some(idx) => idx
        None => {
          let va = verts[lo]
          let vb = verts[hi]
          let vm = normalize_v3({
            x: (va.x + vb.x) * 0.5,
            y: (va.y + vb.y) * 0.5,
            z: (va.z + vb.z) * 0.5,
          })
          let idx = verts.length()
          verts.push(vm)
          mid_cache[key] = idx
          idx
        }
      }
    }
    for f = 0; f < nf; f = f + 1 {
      let i0 = faces[f * 3]
      let i1 = faces[f * 3 + 1]
      let i2 = faces[f * 3 + 2]
      let a = get_mid(i0, i1)
      let b = get_mid(i1, i2)
      let c = get_mid(i2, i0)
      next_faces.push(i0); next_faces.push(a); next_faces.push(c)
      next_faces.push(i1); next_faces.push(b); next_faces.push(a)
      next_faces.push(i2); next_faces.push(c); next_faces.push(b)
      next_faces.push(a);  next_faces.push(b); next_faces.push(c)
    }
    faces = next_faces
  }

  for i = 0; i < verts.length(); i = i + 1 {
    let v = verts[i]
    verts[i] = { x: cx + v.x * radius, y: cy + v.y * radius, z: cz + v.z * radius }
  }
  { verts, tris: faces }
}

pub fn build_torus(
  cx : Double,
  cy : Double,
  cz : Double,
  major_r : Double,
  minor_r : Double,
  n_u : Int,
  n_v : Int
) -> TriMesh {
  let verts : Array[Vec3] = []
  let tris : Array[Int] = []
  let tilt = 0.42
  let ct = cos_approx(tilt)
  let st = sin_approx(tilt)

  for iu = 0; iu < n_u; iu = iu + 1 {
    let u = 2.0 * pi * iu.to_double() / n_u.to_double()
    let cu = cos_approx(u)
    let su = sin_approx(u)
    for iv = 0; iv < n_v; iv = iv + 1 {
      let v = 2.0 * pi * iv.to_double() / n_v.to_double()
      let cv = cos_approx(v)
      let sv = sin_approx(v)
      let rr = major_r + minor_r * cv
      let lx = rr * cu
      let ly = rr * su
      let lz = minor_r * sv
      // Tilt slightly around X so faces span all axes cleanly
      let ry = ly * ct - lz * st
      let rz = ly * st + lz * ct
      verts.push({ x: cx + lx, y: cy + ry, z: cz + rz })
    }
  }

  for iu = 0; iu < n_u; iu = iu + 1 {
    let nu = (iu + 1) % n_u
    for iv = 0; iv < n_v; iv = iv + 1 {
      let nv = (iv + 1) % n_v
      let a = iu * n_v + iv
      let b = nu * n_v + iv
      let c = nu * n_v + nv
      let d = iu * n_v + nv
      tris.push(a); tris.push(b); tris.push(c)
      tris.push(a); tris.push(c); tris.push(d)
    }
  }

  { verts, tris }
}
