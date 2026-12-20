// Procedural manifold control cages for Catmull-Clark subdivision + creases:
// 1. Closed genus-0 L-bracket / stepped block (with sharp/semi-sharp creases vs smooth copy)
// 2. Closed genus-1 toroidal quad ring (with spiral semi-sharp creases)
// 3. Open boundary hyperbolic saddle shell (with central crease spine)

fn build_cuboid_with_creases(sharpness : Double) -> HalfEdgeMesh {
  // 2-unit stepped prism (8-vertex base + 4-vertex top step = 12 vertices, 10 quads? Let's build a clean 2x1x1 + 1x1x1 L-block!)
  // Actually let's build an exact 12-vertex stepped L-prism (extruded 6-gon L profile along Z in [0, 1]):
  // 2D L-profile CCW in XY:
  //   0: (0, 0), 1: (2, 0), 2: (2, 1), 3: (1, 1), 4: (1, 2), 5: (0, 2)
  // Front Z=1 (CCW): [0, 1, 2, 3, 4, 5] (6-gon) -> exercises non-quad -> quad conversion!
  // Back Z=0 (CW from front = outward -Z): [6, 11, 10, 9, 8, 7]
  // Side quads around perimeter: (k, next, next+6, k+6) outward!
  let pos : Array[Vec3] = [
    Vec3::new(0.0, 0.0, 1.0), // 0
    Vec3::new(2.0, 0.0, 1.0), // 1
    Vec3::new(2.0, 1.0, 1.0), // 2
    Vec3::new(1.0, 1.0, 1.0), // 3
    Vec3::new(1.0, 2.0, 1.0), // 4
    Vec3::new(0.0, 2.0, 1.0), // 5
    Vec3::new(0.0, 0.0, 0.0), // 6
    Vec3::new(2.0, 0.0, 0.0), // 7
    Vec3::new(2.0, 1.0, 0.0), // 8
    Vec3::new(1.0, 1.0, 0.0), // 9
    Vec3::new(1.0, 2.0, 0.0), // 10
    Vec3::new(0.0, 2.0, 0.0), // 11
  ]
  let faces : Array[Array[Int]] = [
    [0, 1, 2, 3, 4, 5],
    [6, 11, 10, 9, 8, 7],
    [0, 6, 7, 1],
    [1, 7, 8, 2],
    [2, 8, 9, 3],
    [3, 9, 10, 4],
    [4, 10, 11, 5],
    [5, 11, 6, 0],
  ]
  let creases : Array[EdgeCrease] = []
  if sharpness > 0.0 {
    // Crease the front rim & inner corner edge (3-9) and base bottom edges
    for k = 0; k < 6; k = k + 1 {
      let kn = (k + 1) % 6
      creases.push({ v0: k, v1: kn, sharpness })
    }
    creases.push({ v0: 3, v1: 9, sharpness: sharpness * 0.5 })
    creases.push({ v0: 0, v1: 6, sharpness: sharpness * 0.5 })
  }
  HalfEdgeMesh::from_indexed_faces(pos, faces, creases)
}

fn build_torus_cage(nu : Int, nv : Int, major_r : Double, minor_r : Double) -> HalfEdgeMesh {
  let pos : Array[Vec3] = []
  for i = 0; i < nu; i = i + 1 {
    let u = TWO_PI * i.to_double() / nu.to_double()
    let cu = cos_d(u)
    let su = sin_d(u)
    for j = 0; j < nv; j = j + 1 {
      let v = TWO_PI * j.to_double() / nv.to_double()
      let cv = cos_d(v)
      let sv = sin_d(v)
      let r = major_r + minor_r * cv
      pos.push(Vec3::new(r * cu, minor_r * sv, r * su))
    }
  }

  let faces : Array[Array[Int]] = []
  let creases : Array[EdgeCrease] = []
  for i = 0; i < nu; i = i + 1 {
    let in_ = (i + 1) % nu
    for j = 0; j < nv; j = j + 1 {
      let jn = (j + 1) % nv
      let a = i * nv + j
      let b = in_ * nv + j
      let c = in_ * nv + jn
      let d = i * nv + jn
      // Outward CCW winding
      faces.push([a, d, c, b])
      if j == 0 {
        creases.push({ v0: a, v1: b, sharpness: 1.6 })
      }
      if j == 2 && (i % 2) == 0 {
        creases.push({ v0: a, v1: d, sharpness: 0.75 })
      }
    }
  }
  HalfEdgeMesh::from_indexed_faces(pos, faces, creases)
}

fn build_open_saddle_shell(nx : Int, nz : Int) -> HalfEdgeMesh {
  let pos : Array[Vec3] = []
  let row = nx + 1
  for iz = 0; iz <= nz; iz = iz + 1 {
    let fz = (iz.to_double() / nz.to_double() - 0.5) * 4.0
    for ix = 0; ix <= nx; ix = ix + 1 {
      let fx = (ix.to_double() / nx.to_double() - 0.5) * 4.0
      let fy = 0.28 * (fx * fx - fz * fz) + 0.15 * cos_d(fx * 1.4)
      pos.push(Vec3::new(fx, fy, fz))
    }
  }
  let faces : Array[Array[Int]] = []
  let creases : Array[EdgeCrease] = []
  for iz = 0; iz < nz; iz = iz + 1 {
    for ix = 0; ix < nx; ix = ix + 1 {
      let a = iz * row + ix
      let b = (iz + 1) * row + ix
      let c = (iz + 1) * row + ix + 1
      let d = iz * row + ix + 1
      faces.push([a, b, c, d])
      if ix == nx / 2 {
        creases.push({ v0: a, v1: b, sharpness: 2.0 })
      }
    }
  }
  HalfEdgeMesh::from_indexed_faces(pos, faces, creases)
}
