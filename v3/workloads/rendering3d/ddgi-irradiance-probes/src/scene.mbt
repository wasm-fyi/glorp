// Architectural Atrium Scene for DDGI Multi-Bounce Global Illumination

struct AabbPrim {
  bmin : Vec3
  bmax : Vec3
  albedo : Vec3
  emission : Vec3
}

struct SpherePrim {
  center : Vec3
  radius : Double
  albedo : Vec3
  emission : Vec3
}

struct Hit {
  hit : Bool
  t : Double
  pos : Vec3
  normal : Vec3
  albedo : Vec3
  emission : Vec3
  backface : Bool
}

struct Scene {
  boxes : Array[AabbPrim]
  spheres : Array[SpherePrim]
  sun_dir : Vec3
  sun_radiance : Vec3
  sky_zenith : Vec3
  sky_horizon : Vec3
}

fn build_atrium_scene() -> Scene {
  let boxes : Array[AabbPrim] = [
    // Floor (warm limestone)
    { bmin: Vec3::new(-4.5, -0.2, -4.5), bmax: Vec3::new(4.5, 0.0, 4.5), albedo: Vec3::new(0.74, 0.72, 0.67), emission: Vec3::zero() },
    // Left crimson bounce wall
    { bmin: Vec3::new(-4.5, 0.0, -4.5), bmax: Vec3::new(-4.2, 4.2, 4.5), albedo: Vec3::new(0.80, 0.16, 0.14), emission: Vec3::zero() },
    // Right emerald/teal bounce wall
    { bmin: Vec3::new(4.2, 0.0, -4.5), bmax: Vec3::new(4.5, 4.2, 4.5), albedo: Vec3::new(0.14, 0.66, 0.56), emission: Vec3::zero() },
    // Back sandstone wall
    { bmin: Vec3::new(-4.2, 0.0, -4.5), bmax: Vec3::new(4.2, 4.2, -4.2), albedo: Vec3::new(0.72, 0.70, 0.66), emission: Vec3::zero() },
    // Partial ceiling with central skylight opening (leaves x in [-1.8, 1.8], z in [-1.8, 1.8] open to sun/sky)
    { bmin: Vec3::new(-4.5, 4.0, -4.5), bmax: Vec3::new(-1.8, 4.2, 4.5), albedo: Vec3::new(0.78, 0.77, 0.75), emission: Vec3::zero() },
    { bmin: Vec3::new(1.8, 4.0, -4.5), bmax: Vec3::new(4.5, 4.2, 4.5), albedo: Vec3::new(0.78, 0.77, 0.75), emission: Vec3::zero() },
    { bmin: Vec3::new(-1.8, 4.0, -4.5), bmax: Vec3::new(1.8, 4.2, -1.8), albedo: Vec3::new(0.78, 0.77, 0.75), emission: Vec3::zero() },
    { bmin: Vec3::new(-1.8, 4.0, 1.8), bmax: Vec3::new(1.8, 4.2, 4.5), albedo: Vec3::new(0.78, 0.77, 0.75), emission: Vec3::zero() },
    // Four atrium columns casting strong GI bounce shadows
    { bmin: Vec3::new(-2.1, 0.0, -2.1), bmax: Vec3::new(-1.5, 4.0, -1.5), albedo: Vec3::new(0.84, 0.80, 0.72), emission: Vec3::zero() },
    { bmin: Vec3::new(1.5, 0.0, -2.1), bmax: Vec3::new(2.1, 4.0, -1.5), albedo: Vec3::new(0.84, 0.80, 0.72), emission: Vec3::zero() },
    { bmin: Vec3::new(-2.1, 0.0, 1.5), bmax: Vec3::new(-1.5, 4.0, 2.1), albedo: Vec3::new(0.84, 0.80, 0.72), emission: Vec3::zero() },
    { bmin: Vec3::new(1.5, 0.0, 1.5), bmax: Vec3::new(2.1, 4.0, 2.1), albedo: Vec3::new(0.84, 0.80, 0.72), emission: Vec3::zero() },
    // Central amber-lit dais & cobalt step block
    { bmin: Vec3::new(-0.9, 0.0, -0.9), bmax: Vec3::new(0.9, 0.55, 0.9), albedo: Vec3::new(0.68, 0.64, 0.58), emission: Vec3::zero() },
    // Warm architectural wall sconce emitting local bounce light
    { bmin: Vec3::new(-4.18, 1.9, -0.7), bmax: Vec3::new(-3.98, 2.6, 0.7), albedo: Vec3::splat(1.0), emission: Vec3::new(9.5, 5.2, 1.8) },
  ]

  let spheres : Array[SpherePrim] = [
    // Central matte ivory sculpture sphere
    { center: Vec3::new(0.0, 1.25, 0.0), radius: 0.70, albedo: Vec3::new(0.88, 0.86, 0.82), emission: Vec3::zero() },
    // Cobalt blue accent orb
    { center: Vec3::new(1.2, 0.55, -0.4), radius: 0.55, albedo: Vec3::new(0.18, 0.36, 0.84), emission: Vec3::zero() },
    // Warm terracotta accent orb
    { center: Vec3::new(-1.1, 0.48, 0.6), radius: 0.48, albedo: Vec3::new(0.86, 0.42, 0.16), emission: Vec3::zero() },
  ]

  {
    boxes,
    spheres,
    sun_dir: Vec3::new(0.32, 0.88, 0.35).normalize(),
    sun_radiance: Vec3::new(5.8, 5.2, 4.3),
    sky_zenith: Vec3::new(0.32, 0.56, 0.92),
    sky_horizon: Vec3::new(0.68, 0.78, 0.90),
  }
}

fn intersect_aabb(orig : Vec3, dir : Vec3, b : AabbPrim, tmax : Double) -> (Bool, Double, Vec3, Bool) {
  let inv_x = if abs_d(dir.x) > 1.0e-9 { 1.0 / dir.x } else { 1.0e9 }
  let inv_y = if abs_d(dir.y) > 1.0e-9 { 1.0 / dir.y } else { 1.0e9 }
  let inv_z = if abs_d(dir.z) > 1.0e-9 { 1.0 / dir.z } else { 1.0e9 }

  let tx1 = (b.bmin.x - orig.x) * inv_x
  let tx2 = (b.bmax.x - orig.x) * inv_x
  let ty1 = (b.bmin.y - orig.y) * inv_y
  let ty2 = (b.bmax.y - orig.y) * inv_y
  let tz1 = (b.bmin.z - orig.z) * inv_z
  let tz2 = (b.bmax.z - orig.z) * inv_z

  let tmin_v = max_d(max_d(min_d(tx1, tx2), min_d(ty1, ty2)), min_d(tz1, tz2))
  let tmax_v = min_d(min_d(max_d(tx1, tx2), max_d(ty1, ty2)), max_d(tz1, tz2))

  if tmax_v < max_d(tmin_v, 1.0e-4) {
    return (false, tmax, Vec3::zero(), false)
  }

  let backface = tmin_v <= 1.0e-4
  let t = if backface { tmax_v } else { tmin_v }
  if t <= 1.0e-4 || t >= tmax {
    return (false, tmax, Vec3::zero(), false)
  }

  let p = orig.add(dir.scale(t))
  let eps = 1.0e-3
  let n = if abs_d(p.x - b.bmin.x) < eps {
    Vec3::new(-1.0, 0.0, 0.0)
  } else if abs_d(p.x - b.bmax.x) < eps {
    Vec3::new(1.0, 0.0, 0.0)
  } else if abs_d(p.y - b.bmin.y) < eps {
    Vec3::new(0.0, -1.0, 0.0)
  } else if abs_d(p.y - b.bmax.y) < eps {
    Vec3::new(0.0, 1.0, 0.0)
  } else if abs_d(p.z - b.bmin.z) < eps {
    Vec3::new(0.0, 0.0, -1.0)
  } else {
    Vec3::new(0.0, 0.0, 1.0)
  }
  (true, t, n, backface)
}

fn intersect_scene(scene : Scene, orig : Vec3, dir_in : Vec3, tmax : Double) -> Hit {
  let dir = dir_in.normalize()
  let mut best_t = tmax
  let mut best_hit = false
  let mut best_pos = Vec3::zero()
  let mut best_n = Vec3::new(0.0, 1.0, 0.0)
  let mut best_alb = Vec3::zero()
  let mut best_emit = Vec3::zero()
  let mut best_back = false

  let nb = scene.boxes.length()
  for i = 0; i < nb; i = i + 1 {
    let b = scene.boxes[i]
    let (ok, t, n, back) = intersect_aabb(orig, dir, b, best_t)
    if ok {
      best_hit = true
      best_t = t
      best_pos = orig.add(dir.scale(t))
      best_n = n
      best_alb = b.albedo
      best_emit = b.emission
      best_back = back
    }
  }

  let ns = scene.spheres.length()
  for i = 0; i < ns; i = i + 1 {
    let sp = scene.spheres[i]
    let oc = orig.sub(sp.center)
    let b = oc.dot(dir)
    let c = oc.dot(oc) - sp.radius * sp.radius
    let disc = b * b - c
    if disc > 0.0 {
      let sd = disc.sqrt()
      let t1 = -b - sd
      let t2 = -b + sd
      if t1 > 1.0e-4 && t1 < best_t {
        best_hit = true
        best_t = t1
        best_pos = orig.add(dir.scale(t1))
        best_n = best_pos.sub(sp.center).normalize()
        best_alb = sp.albedo
        best_emit = sp.emission
        best_back = false
      } else if t1 <= 1.0e-4 && t2 > 1.0e-4 && t2 < best_t {
        best_hit = true
        best_t = t2
        best_pos = orig.add(dir.scale(t2))
        best_n = best_pos.sub(sp.center).normalize()
        best_alb = sp.albedo
        best_emit = sp.emission
        best_back = true
      }
    }
  }

  {
    hit: best_hit,
    t: best_t,
    pos: best_pos,
    normal: best_n,
    albedo: best_alb,
    emission: best_emit,
    backface: best_back,
  }
}

fn sample_sky(scene : Scene, dir : Vec3) -> Vec3 {
  let t = clamp_d(dir.y * 0.5 + 0.5, 0.0, 1.0)
  let base = scene.sky_horizon.lerp(scene.sky_zenith, t)
  let sun_cos = max_d(0.0, dir.dot(scene.sun_dir))
  base.add(scene.sun_radiance.scale(@math.pow(sun_cos, 24.0)))
}

fn shadow_visible(scene : Scene, pos : Vec3, normal : Vec3, l_dir : Vec3, max_dist : Double) -> Bool {
  let h = intersect_scene(scene, pos.add(normal.scale(2.0e-3)), l_dir, max_dist)
  !h.hit
}
