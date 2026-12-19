// Architectural Cornell-gallery radiosity patch mesh generator.
// Subdivides room walls, ceiling luminaire, interior monoliths, and central baffle
// into oriented quadrilateral patches with exact area, centroid, normal, reflectance,
// and initial emittance.

const SURF_FLOOR : Int = 0
const SURF_CEILING : Int = 1
const SURF_LEFT_RED : Int = 2
const SURF_RIGHT_GREEN : Int = 3
const SURF_BACK : Int = 4
const SURF_FRONT : Int = 5
const SURF_TALL_BOX : Int = 6
const SURF_SHORT_BOX : Int = 7
const SURF_BAFFLE : Int = 8
const SURF_LIGHT : Int = 9

priv struct Patch {
  v0 : Vec3
  v1 : Vec3
  v2 : Vec3
  v3 : Vec3
  center : Vec3
  normal : Vec3
  area : Double
  reflectance : Rgb
  emission : Rgb
  mut rad : Rgb
  mut unshot : Rgb
  surface_id : Int
}

priv struct RadiosityMesh {
  patches : Array[Patch]
  total_area : Double
  avg_reflectance : Rgb
  initial_emitted_power : Double
}

fn make_patch(
  v0 : Vec3,
  v1 : Vec3,
  v2 : Vec3,
  v3 : Vec3,
  expected_normal : Vec3,
  reflectance : Rgb,
  emission : Rgb,
  surface_id : Int
) -> Patch {
  let e1 = v1.sub(v0)
  let e2 = v2.sub(v0)
  let e3 = v3.sub(v0)
  let c1 = e1.cross(e2)
  let c2 = e2.cross(e3)
  let area = 0.5 * c1.len() + 0.5 * c2.len()
  let mut n = c1.add(c2).normalize()
  let mut p1 = v1
  let mut p3 = v3
  // Ensure winding matches outward expected_normal
  if n.dot(expected_normal) < 0.0 {
    n = n.scale(-1.0)
    let tmp = p1
    p1 = p3
    p3 = tmp
  }
  let center = v0.add(p1).add(v2).add(p3).scale(0.25)
  {
    v0,
    v1: p1,
    v2,
    v3: p3,
    center,
    normal: n,
    area,
    reflectance,
    emission,
    rad: emission,
    unshot: emission,
    surface_id,
  }
}

/// Subdivide a rectangular panel defined by origin `o`, edge vectors `u_vec` and `v_vec`,
/// into `nu x nv` quad patches facing `normal`.
fn add_subdivided_quad(
  patches : Array[Patch],
  origin : Vec3,
  u_vec : Vec3,
  v_vec : Vec3,
  normal : Vec3,
  nu : Int,
  nv : Int,
  reflectance : Rgb,
  emission : Rgb,
  surface_id : Int
) -> Unit {
  let inv_u = 1.0 / nu.to_double()
  let inv_v = 1.0 / nv.to_double()
  for iy = 0; iy < nv; iy = iy + 1 {
    let tv0 = iy.to_double() * inv_v
    let tv1 = (iy + 1).to_double() * inv_v
    for ix = 0; ix < nu; ix = ix + 1 {
      let tu0 = ix.to_double() * inv_u
      let tu1 = (ix + 1).to_double() * inv_u
      let p0 = origin.add(u_vec.scale(tu0)).add(v_vec.scale(tv0))
      let p1 = origin.add(u_vec.scale(tu1)).add(v_vec.scale(tv0))
      let p2 = origin.add(u_vec.scale(tu1)).add(v_vec.scale(tv1))
      let p3 = origin.add(u_vec.scale(tu0)).add(v_vec.scale(tv1))
      patches.push(
        make_patch(p0, p1, p2, p3, normal, reflectance, emission, surface_id),
      )
    }
  }
}

/// Add a rotated architectural box (4 vertical walls + top cap) resting at y = 0.
fn add_rotated_box(
  patches : Array[Patch],
  cx : Double,
  cz : Double,
  hx : Double,
  hy : Double,
  hz : Double,
  cos_a : Double,
  sin_a : Double,
  n_horiz : Int,
  n_vert : Int,
  reflectance : Rgb,
  surface_id : Int
) -> Unit {
  let ux = Vec3::new(cos_a, 0.0, -sin_a)
  let uz = Vec3::new(sin_a, 0.0, cos_a)
  let uy = Vec3::new(0.0, 1.0, 0.0)
  let base_c = Vec3::new(cx, 0.0, cz)

  // Corners on floor y = 0
  let c00 = base_c.sub(ux.scale(hx)).sub(uz.scale(hz))
  let c10 = base_c.add(ux.scale(hx)).sub(uz.scale(hz))
  let c11 = base_c.add(ux.scale(hx)).add(uz.scale(hz))
  let c01 = base_c.sub(ux.scale(hx)).add(uz.scale(hz))
  let up = uy.scale(hy)
  let zero_em = Rgb::zero()

  // Front (+uz)
  add_subdivided_quad(
    patches,
    c01,
    ux.scale(2.0 * hx),
    up,
    uz,
    n_horiz,
    n_vert,
    reflectance,
    zero_em,
    surface_id,
  )
  // Back (-uz)
  add_subdivided_quad(
    patches,
    c10,
    ux.scale(-2.0 * hx),
    up,
    uz.scale(-1.0),
    n_horiz,
    n_vert,
    reflectance,
    zero_em,
    surface_id,
  )
  // Right (+ux)
  add_subdivided_quad(
    patches,
    c11,
    uz.scale(-2.0 * hz),
    up,
    ux,
    n_horiz,
    n_vert,
    reflectance,
    zero_em,
    surface_id,
  )
  // Left (-ux)
  add_subdivided_quad(
    patches,
    c00,
    uz.scale(2.0 * hz),
    up,
    ux.scale(-1.0),
    n_horiz,
    n_vert,
    reflectance,
    zero_em,
    surface_id,
  )
  // Top (+uy)
  add_subdivided_quad(
    patches,
    c00.add(up),
    ux.scale(2.0 * hx),
    uz.scale(2.0 * hz),
    uy,
    n_horiz,
    n_horiz,
    reflectance,
    zero_em,
    surface_id,
  )
}

/// Construct the Cornell Box + Twin Rotated Monoliths + Acoustic Ceiling Baffle scene (~348 patches).
fn build_radiosity_scene() -> RadiosityMesh {
  let patches : Array[Patch] = Array(capacity=384)
  let white = Rgb::new(0.74, 0.74, 0.74)
  let warm_stone = Rgb::new(0.75, 0.74, 0.72)
  let cool_slate = Rgb::new(0.68, 0.70, 0.72)
  let red_wall = Rgb::new(0.82, 0.10, 0.10)
  let green_wall = Rgb::new(0.10, 0.80, 0.12)
  let amber_baffle = Rgb::new(0.72, 0.70, 0.64)
  let light_refl = Rgb::new(0.85, 0.85, 0.85)
  let light_emit = Rgb::new(24.0, 24.0, 24.0)
  let zero_em = Rgb::zero()

  // Room dimensions: x in [0, 4], y in [0, 4], z in [0, 4]
  // 1. Floor (y = 0, normal +Y): 5x5 = 25 patches
  add_subdivided_quad(
    patches,
    Vec3::new(0.0, 0.0, 0.0),
    Vec3::new(4.0, 0.0, 0.0),
    Vec3::new(0.0, 0.0, 4.0),
    Vec3::new(0.0, 1.0, 0.0),
    5,
    5,
    white,
    zero_em,
    SURF_FLOOR,
  )

  // 2. Ceiling (y = 4, normal -Y): 6x6 grid where center 2x2 patches form the luminaire
  let inv6 = 4.0 / 6.0
  for iz = 0; iz < 6; iz = iz + 1 {
    for ix = 0; ix < 6; ix = ix + 1 {
      let x0 = ix.to_double() * inv6
      let x1 = (ix + 1).to_double() * inv6
      let z0 = iz.to_double() * inv6
      let z1 = (iz + 1).to_double() * inv6
      let is_light = ix >= 2 && ix <= 3 && iz >= 2 && iz <= 3
      let refl = if is_light { light_refl } else { white }
      let emit = if is_light { light_emit } else { zero_em }
      let sid = if is_light { SURF_LIGHT } else { SURF_CEILING }
      patches.push(
        make_patch(
          Vec3::new(x0, 4.0, z0),
          Vec3::new(x0, 4.0, z1),
          Vec3::new(x1, 4.0, z1),
          Vec3::new(x1, 4.0, z0),
          Vec3::new(0.0, -1.0, 0.0),
          refl,
          emit,
          sid,
        ),
      )
    }
  }

  // 3. Left Wall (x = 0, normal +X, Crimson): 5x5 = 25 patches
  add_subdivided_quad(
    patches,
    Vec3::new(0.0, 0.0, 0.0),
    Vec3::new(0.0, 0.0, 4.0),
    Vec3::new(0.0, 4.0, 0.0),
    Vec3::new(1.0, 0.0, 0.0),
    5,
    5,
    red_wall,
    zero_em,
    SURF_LEFT_RED,
  )

  // 4. Right Wall (x = 4, normal -X, Emerald): 5x5 = 25 patches
  add_subdivided_quad(
    patches,
    Vec3::new(4.0, 0.0, 4.0),
    Vec3::new(0.0, 0.0, -4.0),
    Vec3::new(0.0, 4.0, 0.0),
    Vec3::new(-1.0, 0.0, 0.0),
    5,
    5,
    green_wall,
    zero_em,
    SURF_RIGHT_GREEN,
  )

  // 5. Back Wall (z = 0, normal +Z): 5x5 = 25 patches
  add_subdivided_quad(
    patches,
    Vec3::new(0.0, 0.0, 0.0),
    Vec3::new(4.0, 0.0, 0.0),
    Vec3::new(0.0, 4.0, 0.0),
    Vec3::new(0.0, 0.0, 1.0),
    5,
    5,
    cool_slate,
    zero_em,
    SURF_BACK,
  )

  // 6. Front Wall (z = 4, normal -Z): 4x4 = 16 patches
  add_subdivided_quad(
    patches,
    Vec3::new(4.0, 0.0, 4.0),
    Vec3::new(-4.0, 0.0, 0.0),
    Vec3::new(0.0, 4.0, 0.0),
    Vec3::new(0.0, 0.0, -1.0),
    4,
    4,
    white,
    zero_em,
    SURF_FRONT,
  )

  // 7. Tall rotated monolith (left-rear, angle ~ 18 deg)
  add_rotated_box(
    patches,
    1.32,
    1.38,
    0.58,
    2.35,
    0.58,
    0.9510565162951535,
    0.3090169943749474,
    2,
    3,
    warm_stone,
    SURF_TALL_BOX,
  )

  // 8. Short rotated pedestal box (right-front, angle ~ -20 deg)
  add_rotated_box(
    patches,
    2.72,
    2.48,
    0.56,
    1.18,
    0.56,
    0.9396926207859084,
    -0.3420201433256687,
    2,
    2,
    warm_stone,
    SURF_SHORT_BOX,
  )

  // 9. Suspended acoustic baffle near upper-center (both sides = 12 patches)
  add_subdivided_quad(
    patches,
    Vec3::new(2.05, 2.80, 0.85),
    Vec3::new(0.0, 0.0, 1.45),
    Vec3::new(0.0, 0.65, 0.0),
    Vec3::new(-1.0, 0.0, 0.0),
    3,
    2,
    amber_baffle,
    zero_em,
    SURF_BAFFLE,
  )
  add_subdivided_quad(
    patches,
    Vec3::new(2.09, 2.80, 2.30),
    Vec3::new(0.0, 0.0, -1.45),
    Vec3::new(0.0, 0.65, 0.0),
    Vec3::new(1.0, 0.0, 0.0),
    3,
    2,
    amber_baffle,
    zero_em,
    SURF_BAFFLE,
  )

  // Compute global area, area-weighted average reflectance, and initial emitted power
  let mut total_area = 0.0
  let mut sum_rr = 0.0
  let mut sum_rg = 0.0
  let mut sum_rb = 0.0
  let mut init_emit = 0.0

  for i = 0; i < patches.length(); i = i + 1 {
    let p = patches[i]
    total_area = total_area + p.area
    sum_rr = sum_rr + p.area * p.reflectance.r
    sum_rg = sum_rg + p.area * p.reflectance.g
    sum_rb = sum_rb + p.area * p.reflectance.b
    init_emit = init_emit + p.area * p.emission.sum()
  }

  let inv_a = 1.0 / total_area
  let avg_reflectance = Rgb::new(sum_rr * inv_a, sum_rg * inv_a, sum_rb * inv_a)
  {
    patches,
    total_area,
    avg_reflectance,
    initial_emitted_power: init_emit,
  }
}
