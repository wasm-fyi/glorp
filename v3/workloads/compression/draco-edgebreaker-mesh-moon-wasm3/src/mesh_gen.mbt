/// Procedural 3D closed manifold geodesic icosphere & displaced cube-sphere
/// generators with 14-bit quantized coordinates.

fn sqrt_approx(x : Double) -> Double {
  if x <= 0.0 {
    return 0.0
  }
  let mut g = if x > 1.0 { x * 0.5 } else { 1.0 }
  for _i = 0; _i < 16; _i = _i + 1 {
    g = 0.5 * (g + x / g)
  }
  g
}

fn normalize3(x : Double, y : Double, z : Double) -> (Double, Double, Double) {
  let len = sqrt_approx(x * x + y * y + z * z)
  if len < 1.0e-12 {
    (0.0, 0.0, 1.0)
  } else {
    (x / len, y / len, z / len)
  }
}

fn find_or_add_midpoint(
  verts : Array[(Double, Double, Double)],
  edge_keys : Array[UInt64],
  edge_mids : Array[Int],
  v0 : Int,
  v1 : Int,
) -> Int {
  let a = if v0 < v1 { v0 } else { v1 }
  let b = if v0 < v1 { v1 } else { v0 }
  let key = (a.to_uint64() << 32) | b.to_uint64()
  for i = 0; i < edge_keys.length(); i = i + 1 {
    if edge_keys[i] == key {
      return edge_mids[i]
    }
  }
  let (x0, y0, z0) = verts[a]
  let (x1, y1, z1) = verts[b]
  let mid = normalize3((x0 + x1) * 0.5, (y0 + y1) * 0.5, (z0 + z1) * 0.5)
  let idx = verts.length()
  verts.push(mid)
  edge_keys.push(key)
  edge_mids.push(idx)
  idx
}

fn quantize_coord(val : Double, scale : Double) -> Int {
  let scaled = val * scale
  if scaled >= 0.0 {
    (scaled + 0.5).to_int()
  } else {
    (scaled - 0.5).to_int()
  }
}

/// Build a subdivided geodesic icosphere with deterministic surface relief.
pub fn build_geodesic_icosphere(
  subdivisions : Int,
  relief_amp : Double,
  quant_bits : Int,
) -> CornerTable {
  let t = (1.0 + sqrt_approx(5.0)) * 0.5
  let raw_verts : Array[(Double, Double, Double)] = [
    normalize3(-1.0, t, 0.0),
    normalize3(1.0, t, 0.0),
    normalize3(-1.0, -t, 0.0),
    normalize3(1.0, -t, 0.0),
    normalize3(0.0, -1.0, t),
    normalize3(0.0, 1.0, t),
    normalize3(0.0, -1.0, -t),
    normalize3(0.0, 1.0, -t),
    normalize3(t, 0.0, -1.0),
    normalize3(t, 0.0, 1.0),
    normalize3(-t, 0.0, -1.0),
    normalize3(-t, 0.0, 1.0),
  ]

  let mut tris : Array[Int] = [
    0, 11, 5, 0, 5, 1, 0, 1, 7, 0, 7, 10, 0, 10, 11,
    1, 5, 9, 5, 11, 4, 11, 10, 2, 10, 7, 6, 7, 1, 8,
    3, 9, 4, 3, 4, 2, 3, 2, 6, 3, 6, 8, 3, 8, 9,
    4, 9, 5, 2, 4, 11, 6, 2, 10, 8, 6, 7, 9, 8, 1,
  ]

  for _s = 0; _s < subdivisions; _s = _s + 1 {
    let edge_keys : Array[UInt64] = []
    let edge_mids : Array[Int] = []
    let next_tris : Array[Int] = []
    let mut i = 0
    while i < tris.length() {
      let a = tris[i]
      let b = tris[i + 1]
      let c = tris[i + 2]
      let ab = find_or_add_midpoint(raw_verts, edge_keys, edge_mids, a, b)
      let bc = find_or_add_midpoint(raw_verts, edge_keys, edge_mids, b, c)
      let ca = find_or_add_midpoint(raw_verts, edge_keys, edge_mids, c, a)
      next_tris.push(a)
      next_tris.push(ab)
      next_tris.push(ca)
      next_tris.push(b)
      next_tris.push(bc)
      next_tris.push(ab)
      next_tris.push(c)
      next_tris.push(ca)
      next_tris.push(bc)
      next_tris.push(ab)
      next_tris.push(bc)
      next_tris.push(ca)
      i = i + 3
    }
    tris = next_tris
  }

  let scale = (1 << (quant_bits - 2)).to_double()
  let positions : Array[QuantVert] = []
  for i = 0; i < raw_verts.length(); i = i + 1 {
    let (nx, ny, nz) = raw_verts[i]
    // Smooth harmonic terrain displacement on the unit sphere
    let bump = 1.0 +
      relief_amp * (nx * ny * 3.0 + (nz * nz - 0.5) * 1.5 + nx * nz * 2.0)
    positions.push({
      x: quantize_coord(nx * bump, scale),
      y: quantize_coord(ny * bump, scale),
      z: quantize_coord(nz * bump, scale),
    })
  }

  CornerTable::from_triangles(positions, tris)
}

/// Build a closed subdivided cube-sphere grid mesh with asymmetric ridge relief.
pub fn build_cubesphere_mesh(n : Int, quant_bits : Int) -> CornerTable {
  // 6 faces of n x n quads, stitched by quantized integer grid coordinates
  let pos_keys : Array[UInt64] = []
  let positions : Array[QuantVert] = []
  let tris : Array[Int] = []
  let scale = (1 << (quant_bits - 2)).to_double()

  fn get_vert(fx : Int, fy : Int, fz : Int) -> Int {
    let key = ((fx + 1000).to_uint64() << 40) |
      ((fy + 1000).to_uint64() << 20) |
      (fz + 1000).to_uint64()
    for i = 0; i < pos_keys.length(); i = i + 1 {
      if pos_keys[i] == key {
        return i
      }
    }
    let dx = fx.to_double() / n.to_double()
    let dy = fy.to_double() / n.to_double()
    let dz = fz.to_double() / n.to_double()
    let (nx, ny, nz) = normalize3(dx, dy, dz)
    let wave = 1.0 + 0.14 * (nx * nx * ny + nz * 0.7 - ny * nz * 1.3)
    let id = positions.length()
    pos_keys.push(key)
    positions.push({
      x: quantize_coord(nx * wave, scale),
      y: quantize_coord(ny * wave, scale),
      z: quantize_coord(nz * wave, scale),
    })
    id
  }

  // Face helper mapping (u, v) in [-n..n] step 2 -> 3D integer cube coordinates
  fn emit_face(
    u_to_xyz : (Int, Int) -> (Int, Int, Int),
  ) -> Unit {
    for j = 0; j < n; j = j + 1 {
      for i = 0; i < n; i = i + 1 {
        let u0 = -n + 2 * i
        let u1 = u0 + 2
        let v0 = -n + 2 * j
        let v1 = v0 + 2
        let (x00, y00, z00) = u_to_xyz(u0, v0)
        let (x10, y10, z10) = u_to_xyz(u1, v0)
        let (x11, y11, z11) = u_to_xyz(u1, v1)
        let (x01, y01, z01) = u_to_xyz(u0, v1)
        let a = get_vert(x00, y00, z00)
        let b = get_vert(x10, y10, z10)
        let c = get_vert(x11, y11, z11)
        let d = get_vert(x01, y01, z01)
        tris.push(a)
        tris.push(b)
        tris.push(c)
        tris.push(a)
        tris.push(c)
        tris.push(d)
      }
    }
  }

  emit_face(fn(u, v) { (u, v, n) }) // +Z
  emit_face(fn(u, v) { (-u, v, -n) }) // -Z
  emit_face(fn(u, v) { (n, v, -u) }) // +X
  emit_face(fn(u, v) { (-n, v, u) }) // -X
  emit_face(fn(u, v) { (u, n, -v) }) // +Y
  emit_face(fn(u, v) { (u, -n, v) }) // -Y

  CornerTable::from_triangles(positions, tris)
}
