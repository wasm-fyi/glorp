///|
fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

///|
fn hash_f64(h : UInt64, x : Double) -> UInt64 {
  let scaled = x * 100000.0
  let clamped = if scaled > 1.0e14 {
    1.0e14
  } else if scaled < -1.0e14 {
    -1.0e14
  } else {
    scaled
  }
  fnv_mix(h, clamped.round().to_int64().reinterpret_as_uint64())
}

///|
fn hash_solid(h_in : UInt64, solid : CsgSolid) -> UInt64 {
  let (vol, area) = solid_volume_and_area(solid)
  let mut h = fnv_mix(h_in, solid.polygons.length().to_uint64())
  h = hash_f64(h, vol)
  h = hash_f64(h, area)
  for i = 0; i < solid.polygons.length(); i = i + 1 {
    let p = solid.polygons[i]
    h = fnv_mix(h, p.tag.to_uint64())
    h = fnv_mix(h, p.verts.length().to_uint64())
    h = hash_f64(h, p.plane.w)
    for k = 0; k < p.verts.length(); k = k + 1 {
      h = hash_f64(h, p.verts[k].x)
      h = hash_f64(h, p.verts[k].y)
      h = hash_f64(h, p.verts[k].z)
    }
  }
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // Pipeline 1: CAD Mechanical Mounting Bracket via CSG Union -> Subtract -> Intersect
  let base_block = make_box(0.0, 0.0, 0.0, 2.2, 1.4, 0.6, 1)
  let top_boss = make_cylinder(0.0, 0.0, 0.45, 0.95, 0.85, 14, 2, 2)
  let bore_z = make_cylinder(0.0, 0.0, 0.0, 0.48, 2.0, 12, 2, 3)
  let bore_x = make_cylinder(0.0, 0.0, 0.0, 0.36, 3.0, 10, 0, 4)
  let clamp_box = make_box(0.2, 0.0, 0.1, 2.0, 1.25, 1.15, 5)

  let bracket_u = base_block.union(top_boss)
  let bracket_drilled = bracket_u.subtract(bore_z).subtract(bore_x)
  let bracket_final = bracket_drilled.intersect(clamp_box)
  h = hash_solid(h, bracket_final)

  // Pipeline 2: Dual Geodesic Icosphere Union carved by Octahedral & Cylindrical Voids
  let sph_a = make_icosphere(-0.65, 0.0, 0.0, 1.35, 10)
  let sph_b = make_icosphere(0.65, 0.0, 0.0, 1.35, 11)
  let oct_core = make_octahedron(0.0, 0.0, 0.0, 0.95, 12)
  let cyl_y = make_cylinder(0.0, 0.0, 0.0, 0.42, 2.2, 12, 1, 13)

  let merged_spheres = sph_a.union(sph_b)
  let cavity = oct_core.union(cyl_y)
  let sculpted = merged_spheres.subtract(cavity)
  h = hash_solid(h, sculpted)

  h
}
