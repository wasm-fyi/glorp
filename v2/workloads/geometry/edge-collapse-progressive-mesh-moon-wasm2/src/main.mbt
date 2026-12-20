// Benchmark entrypoint: Hoppe Progressive Mesh LOD Vertex-Split Stream

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn fnv_f64(h : UInt64, x : Double) -> UInt64 {
  let q = (x * 1000000.0).to_int64()
  fnv_u64(h, q.reinterpret_as_uint64())
}

// Synthesize a closed genus-1 modulated bumpy torus mesh (32 x 20 = 640 vertices, 1280 faces)
fn build_modulated_torus(major_n : Int, minor_n : Int) -> PMMesh {
  let pts : Array[Vec3] = Array(capacity=major_n * minor_n)
  let two_pi = 2.0 * @math.PI
  for i = 0; i < major_n; i = i + 1 {
    let u = two_pi * i.to_double() / major_n.to_double()
    let cu = @math.cos(u)
    let su = @math.sin(u)
    for j = 0; j < minor_n; j = j + 1 {
      let v = two_pi * j.to_double() / minor_n.to_double()
      let bump = 0.14 * @math.sin(3.0 * u + 2.0 * v) + 0.08 * @math.cos(5.0 * u - 3.0 * v)
      let r_minor = 0.72 + bump
      let rr = 2.1 + r_minor * @math.cos(v)
      let zz = r_minor * @math.sin(v)
      pts.push(Vec3::new(rr * cu, rr * su, zz))
    }
  }
  let tris : Array[(Int, Int, Int)] = Array(capacity=major_n * minor_n * 2)
  for i = 0; i < major_n; i = i + 1 {
    let ni = (i + 1) % major_n
    for j = 0; j < minor_n; j = j + 1 {
      let nj = (j + 1) % minor_n
      let v00 = i * minor_n + j
      let v10 = ni * minor_n + j
      let v11 = ni * minor_n + nj
      let v01 = i * minor_n + nj
      tris.push((v00, v10, v11))
      tris.push((v00, v11, v01))
    }
  }
  PMMesh::new(pts, tris)
}

pub fn benchmark() -> UInt64 {
  let mut h = 14695981039346656037UL

  let orig = build_modulated_torus(28, 18)
  let orig_verts = orig.alive_verts
  let orig_faces = orig.alive_faces
  let orig_area = orig.surface_area()

  let mesh = build_modulated_torus(28, 18)
  let (ok0, e0) = mesh.verify_closed_manifold()
  if !ok0 || e0 != 0 {
    return 0xDEAD0001UL
  }

  // 1. Simplify from 1008 faces down to ~140-face coarse base mesh
  let pm = build_progressive_mesh(mesh, 140)
  let (ok_base, e_base) = pm.mesh.verify_closed_manifold()
  if !ok_base || e_base != 0 || pm.vsplits.length() < 300 {
    return 0xDEAD0002UL
  }

  h = fnv_u64(h, pm.mesh.alive_verts.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, pm.mesh.alive_faces.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, pm.vsplits.length().to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, pm.rejected_link.val.to_int64().reinterpret_as_uint64())
  h = fnv_u64(h, pm.rejected_fold.val.to_int64().reinterpret_as_uint64())
  h = fnv_f64(h, pm.mesh.surface_area())

  // Hash collapse error curve across the vsplits stream
  let vstep = if pm.vsplits.length() > 64 { pm.vsplits.length() / 64 } else { 1 }
  for i = 0; i < pm.vsplits.length(); i = i + vstep {
    let rec = pm.vsplits[i]
    h = fnv_f64(h, rec.collapse_error)
    h = fnv_f64(h, rec.new_pos.x)
    h = fnv_f64(h, rec.new_pos.y)
    h = fnv_f64(h, rec.new_pos.z)
  }

  // 2. Stream VSplit records backward (coarse -> fine) verifying LOD checkpoints & exact invertibility
  let total_splits = pm.vsplits.length()
  let half_idx = total_splits / 2
  for i = total_splits - 1; i >= 0; i = i - 1 {
    apply_vsplit(pm.mesh, pm.vsplits[i])
    if i == half_idx {
      let (ok_mid, e_mid) = pm.mesh.verify_closed_manifold()
      if !ok_mid || e_mid != 0 {
        return 0xDEAD0003UL
      }
      h = fnv_u64(h, pm.mesh.alive_faces.to_int64().reinterpret_as_uint64())
      h = fnv_f64(h, pm.mesh.surface_area())
    }
  }

  // 3. Assert exact bit-for-bit reconstruction of the original mesh!
  if pm.mesh.alive_verts != orig_verts || pm.mesh.alive_faces != orig_faces {
    return 0xDEAD0004UL
  }
  let (ok_rec, e_rec) = pm.mesh.verify_closed_manifold()
  if !ok_rec || e_rec != 0 {
    return 0xDEAD0005UL
  }
  for i = 0; i < orig_verts; i = i + 1 {
    if pm.mesh.verts[i].pos.sub(orig.verts[i].pos).norm() > 1.0e-12 {
      return 0xDEAD0006UL
    }
  }
  let rec_area = pm.mesh.surface_area()
  if (rec_area - orig_area).abs() > 1.0e-9 {
    return 0xDEAD0007UL
  }

  let buf = Buffer()
  buf.write_uint64_le(h)
  let b = buf.to_bytes()
  for i = 0; i < b.length(); i = i + 1 {
    h = fnv_u64(h, b[i].to_uint64())
  }
  h
}
