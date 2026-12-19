// Smooth C2 Parametric Specular/Dielectric Scene & Exact Differential Geometry

enum SurfaceKind {
  GlassSphere(Vec3, Double)          // center, radius (double-refraction dispersive orb)
  RippledWater(Double, Double, Double) // y0, half_w, half_d (single-refraction wave caustics)
  ParabolicMirror(Vec3, Double, Double) // center, radius, curvature (concave mirror caustic)
  DiffuseFloor(Double)               // y_plane
  BackWall(Double)                   // z_plane
}

enum MaterialKind {
  Diffuse(Vec3)
  Dielectric(Double, Double, Double) // Cauchy dispersive IORs (R, G, B)
  Conductor(Vec3)
}

struct SceneObject {
  id : Int
  surface : SurfaceKind
  material : MaterialKind
}

struct SurfaceDiff {
  p : Vec3
  n : Vec3
  dp_du : Vec3
  dp_dv : Vec3
  dn_du : Vec3
  dn_dv : Vec3
  u : Double
  v : Double
}

struct HitRecord {
  t : Double
  p : Vec3
  n : Vec3
  u : Double
  v : Double
  obj_id : Int
}

struct PointLight {
  pos : Vec3
  intensity : Vec3
  radius : Double
}

struct Scene {
  objects : Array[SceneObject]
  light : PointLight
  glass_id : Int
  water_id : Int
  mirror_id : Int
  floor_id : Int
}

fn build_caustic_scene() -> Scene {
  let objects : Array[SceneObject] = [
    // 0: Floor caustic receiver
    {
      id: 0,
      surface: DiffuseFloor(0.0),
      material: Diffuse(Vec3::new(0.84, 0.82, 0.78)),
    },
    // 1: Dispersive Crown-Glass Caustic Orb (floating slightly above floor)
    {
      id: 1,
      surface: GlassSphere(Vec3::new(-0.85, 0.92, -0.15), 0.78),
      material: Dielectric(1.505, 1.525, 1.552),
    },
    // 2: Rippled Refractive Water Lens Patch on the right side
    {
      id: 2,
      surface: RippledWater(1.05, 1.15, 1.15),
      material: Dielectric(1.328, 1.333, 1.341),
    },
    // 3: Concave Curved Parabolic Mirror Dish behind center
    {
      id: 3,
      surface: ParabolicMirror(Vec3::new(0.0, 0.95, -2.15), 1.05, 0.42),
      material: Conductor(Vec3::new(0.96, 0.84, 0.56)),
    },
    // 4: Warm matte backdrop wall
    {
      id: 4,
      surface: BackWall(-3.6),
      material: Diffuse(Vec3::new(0.32, 0.36, 0.44)),
    },
  ]
  let light : PointLight = {
    pos: Vec3::new(-0.25, 4.35, 0.85),
    intensity: Vec3::new(42.0, 39.5, 36.0),
    radius: 0.08,
  }
  {
    objects,
    light,
    glass_id: 1,
    water_id: 2,
    mirror_id: 3,
    floor_id: 0,
  }
}

// Rippled water surface height & exact first/second derivatives
// Patch centered at (cx=1.25, cz=0.05) with local (u, v) in [-half_w, half_w] x [-half_d, half_d]
fn water_height_derivs(u : Double, v : Double) -> (Double, Double, Double, Double, Double, Double) {
  let a1 = 0.055
  let k1 = 3.1
  let a2 = 0.032
  let k2 = 4.6
  let a3 = 0.022
  let k3 = 5.4

  let s1u = @math.sin(k1 * u)
  let c1u = @math.cos(k1 * u)
  let s1v = @math.sin(k1 * v)
  let c1v = @math.cos(k1 * v)

  let p2 = k2 * (u + 0.65 * v)
  let s2 = @math.sin(p2)
  let c2 = @math.cos(p2)

  let p3 = k3 * (0.75 * u - v)
  let s3 = @math.sin(p3)
  let c3 = @math.cos(p3)

  let h = a1 * s1u * c1v + a2 * s2 + a3 * c3
  let hu = a1 * k1 * c1u * c1v + a2 * k2 * c2 - a3 * k3 * 0.75 * s3
  let hv = -a1 * k1 * s1u * s1v + a2 * k2 * 0.65 * c2 + a3 * k3 * s3

  let huu = -a1 * k1 * k1 * s1u * c1v - a2 * k2 * k2 * s2 - a3 * k3 * k3 * 0.5625 * c3
  let huv = -a1 * k1 * k1 * c1u * s1v - a2 * k2 * k2 * 0.65 * s2 + a3 * k3 * k3 * 0.75 * c3
  let hvv = -a1 * k1 * k1 * s1u * c1v - a2 * k2 * k2 * 0.4225 * s2 - a3 * k3 * k3 * c3
  (h, hu, hv, huu, huv, hvv)
}

// Exact parametric evaluation (p, n, dp/du, dp/dv, dn/du, dn/dv) for Newton-Raphson manifold walks
fn eval_surface_diff(surface : SurfaceKind, u : Double, v : Double) -> SurfaceDiff? {
  match surface {
    GlassSphere(center, r) => {
      // u = theta in (0.04, pi - 0.04), v = phi in R
      let theta = clamp_d(u, 0.04, 3.10159265)
      let phi = v
      let st = @math.sin(theta)
      let ct = @math.cos(theta)
      let sp = @math.sin(phi)
      let cp = @math.cos(phi)

      let n = Vec3::new(st * cp, ct, st * sp)
      let p = center.add(n.scale(r))

      let dn_du = Vec3::new(ct * cp, -st, ct * sp)
      let dn_dv = Vec3::new(-st * sp, 0.0, st * cp)
      let dp_du = dn_du.scale(r)
      let dp_dv = dn_dv.scale(r)
      Some({ p, n, dp_du, dp_dv, dn_du, dn_dv, u: theta, v: phi })
    }
    RippledWater(y0, hw, hd) => {
      if abs_d(u) > hw || abs_d(v) > hd {
        return None
      }
      let cx = 1.25
      let cz = 0.05
      let (h, hu, hv, huu, huv, hvv) = water_height_derivs(u, v)
      let p = Vec3::new(cx + u, y0 + h, cz + v)
      let dp_du = Vec3::new(1.0, hu, 0.0)
      let dp_dv = Vec3::new(0.0, hv, 1.0)
      // Unnormalized normal g = (-hu, 1, -hv), len = sqrt(1 + hu^2 + hv^2)
      let g = Vec3::new(-hu, 1.0, -hv)
      let inv_l = 1.0 / g.norm()
      let n = g.scale(inv_l)
      let dg_du = Vec3::new(-huu, 0.0, -huv)
      let dg_dv = Vec3::new(-huv, 0.0, -hvv)
      // dn = (dg - n * (n · dg)) / ||g||
      let dn_du = dg_du.sub(n.scale(n.dot(dg_du))).scale(inv_l)
      let dn_dv = dg_dv.sub(n.scale(n.dot(dg_dv))).scale(inv_l)
      Some({ p, n, dp_du, dp_dv, dn_du, dn_dv, u, v })
    }
    ParabolicMirror(center, rad, curv) => {
      if u * u + v * v > rad * rad {
        return None
      }
      // Concave mirror facing +Z: z(u, v) = center.z + curv * (u^2 + v^2)
      let z = center.z + curv * (u * u + v * v)
      let p = Vec3::new(center.x + u, center.y + v, z)
      let dp_du = Vec3::new(1.0, 0.0, 2.0 * curv * u)
      let dp_dv = Vec3::new(0.0, 1.0, 2.0 * curv * v)
      // Unnormalized normal g = (-2*curv*u, -2*curv*v, 1) facing +Z
      let g = Vec3::new(-2.0 * curv * u, -2.0 * curv * v, 1.0)
      let inv_l = 1.0 / g.norm()
      let n = g.scale(inv_l)
      let dg_du = Vec3::new(-2.0 * curv, 0.0, 0.0)
      let dg_dv = Vec3::new(0.0, -2.0 * curv, 0.0)
      let dn_du = dg_du.sub(n.scale(n.dot(dg_du))).scale(inv_l)
      let dn_dv = dg_dv.sub(n.scale(n.dot(dg_dv))).scale(inv_l)
      Some({ p, n, dp_du, dp_dv, dn_du, dn_dv, u, v })
    }
    DiffuseFloor(y0) => {
      let p = Vec3::new(u, y0, v)
      let n = Vec3::new(0.0, 1.0, 0.0)
      Some({
        p,
        n,
        dp_du: Vec3::new(1.0, 0.0, 0.0),
        dp_dv: Vec3::new(0.0, 0.0, 1.0),
        dn_du: Vec3::zero(),
        dn_dv: Vec3::zero(),
        u,
        v,
      })
    }
    BackWall(z0) => {
      let p = Vec3::new(u, v, z0)
      let n = Vec3::new(0.0, 0.0, 1.0)
      Some({
        p,
        n,
        dp_du: Vec3::new(1.0, 0.0, 0.0),
        dp_dv: Vec3::new(0.0, 1.0, 0.0),
        dn_du: Vec3::zero(),
        dn_dv: Vec3::zero(),
        u,
        v,
      })
    }
  }
}

fn intersect_object(obj : SceneObject, ray : Ray, t_min : Double, t_max : Double) -> HitRecord? {
  match obj.surface {
    GlassSphere(center, r) => {
      let oc = ray.orig.sub(center)
      let b = oc.dot(ray.dir)
      let c = oc.dot(oc) - r * r
      let disc = b * b - c
      if disc < 0.0 {
        return None
      }
      let sq = disc.sqrt()
      let mut t = -b - sq
      if t < t_min || t > t_max {
        t = -b + sq
        if t < t_min || t > t_max {
          return None
        }
      }
      let p = ray.orig.add(ray.dir.scale(t))
      let n = p.sub(center).scale(1.0 / r)
      let theta = @math.acos(clamp_d(n.y, -1.0, 1.0))
      let phi = @math.atan2(n.z, n.x)
      Some({ t, p, n, u: theta, v: phi, obj_id: obj.id })
    }
    RippledWater(y0, hw, hd) => {
      // Intersect bounding slab [y0 - 0.14, y0 + 0.14], then Newton-refine ray vs heightfield
      let cx = 1.25
      let cz = 0.05
      if abs_d(ray.dir.y) < 1.0e-8 {
        return None
      }
      let t_plane = (y0 - ray.orig.y) / ray.dir.y
      if t_plane < t_min - 0.5 || t_plane > t_max + 0.5 {
        return None
      }
      // Initial guess at mean plane y = y0, then 5 Newton steps on f(t) = ray.y(t) - (y0 + h(u(t), v(t)))
      let mut t = clamp_d(t_plane, t_min, t_max)
      let mut converged = false
      for iter = 0; iter < 6; iter = iter + 1 {
        let px = ray.orig.x + ray.dir.x * t
        let py = ray.orig.y + ray.dir.y * t
        let pz = ray.orig.z + ray.dir.z * t
        let u = px - cx
        let v = pz - cz
        let (h, hu, hv, _, _, _) = water_height_derivs(u, v)
        let f = py - (y0 + h)
        if abs_d(f) < 1.0e-7 {
          converged = true
          break
        }
        let df = ray.dir.y - hu * ray.dir.x - hv * ray.dir.z
        if abs_d(df) < 1.0e-9 {
          break
        }
        t = t - f / df
      }
      if !converged || t < t_min || t > t_max {
        return None
      }
      let p = ray.orig.add(ray.dir.scale(t))
      let u = p.x - cx
      let v = p.z - cz
      if abs_d(u) > hw || abs_d(v) > hd {
        return None
      }
      let (_, hu, hv, _, _, _) = water_height_derivs(u, v)
      let n = Vec3::new(-hu, 1.0, -hv).normalize()
      Some({ t, p, n, u, v, obj_id: obj.id })
    }
    ParabolicMirror(center, rad, curv) => {
      // Solve: (ox - cx + t*dx)^2 + (oy - cy + t*dy)^2 = (oz - cz + t*dz) / curv
      let ox = ray.orig.x - center.x
      let oy = ray.orig.y - center.y
      let oz = ray.orig.z - center.z
      let a = curv * (ray.dir.x * ray.dir.x + ray.dir.y * ray.dir.y)
      let b = 2.0 * curv * (ox * ray.dir.x + oy * ray.dir.y) - ray.dir.z
      let c = curv * (ox * ox + oy * oy) - oz
      let mut best_t = -1.0
      if abs_d(a) < 1.0e-12 {
        if abs_d(b) > 1.0e-12 {
          let t0 = -c / b
          if t0 >= t_min && t0 <= t_max {
            best_t = t0
          }
        }
      } else {
        let disc = b * b - 4.0 * a * c
        if disc >= 0.0 {
          let sq = disc.sqrt()
          let t1 = (-b - sq) / (2.0 * a)
          let t2 = (-b + sq) / (2.0 * a)
          let candidates = [t1, t2]
          for i = 0; i < 2; i = i + 1 {
            let tc = candidates[i]
            if tc >= t_min && tc <= t_max {
              let u = ox + ray.dir.x * tc
              let v = oy + ray.dir.y * tc
              if u * u + v * v <= rad * rad {
                if best_t < 0.0 || tc < best_t {
                  best_t = tc
                }
              }
            }
          }
        }
      }
      if best_t < 0.0 {
        return None
      }
      let p = ray.orig.add(ray.dir.scale(best_t))
      let u = p.x - center.x
      let v = p.y - center.y
      if u * u + v * v > rad * rad {
        return None
      }
      let n = Vec3::new(-2.0 * curv * u, -2.0 * curv * v, 1.0).normalize()
      Some({ t: best_t, p, n, u, v, obj_id: obj.id })
    }
    DiffuseFloor(y0) => {
      if abs_d(ray.dir.y) < 1.0e-9 {
        return None
      }
      let t = (y0 - ray.orig.y) / ray.dir.y
      if t < t_min || t > t_max {
        return None
      }
      let p = ray.orig.add(ray.dir.scale(t))
      if abs_d(p.x) > 5.0 || abs_d(p.z) > 5.0 {
        return None
      }
      Some({ t, p, n: Vec3::new(0.0, 1.0, 0.0), u: p.x, v: p.z, obj_id: obj.id })
    }
    BackWall(z0) => {
      if abs_d(ray.dir.z) < 1.0e-9 {
        return None
      }
      let t = (z0 - ray.orig.z) / ray.dir.z
      if t < t_min || t > t_max {
        return None
      }
      let p = ray.orig.add(ray.dir.scale(t))
      if abs_d(p.x) > 5.5 || p.y < 0.0 || p.y > 5.0 {
        return None
      }
      Some({ t, p, n: Vec3::new(0.0, 0.0, 1.0), u: p.x, v: p.y, obj_id: obj.id })
    }
  }
}

fn trace_scene(scene : Scene, ray : Ray, t_min : Double, t_max : Double) -> HitRecord? {
  let mut best : HitRecord? = None
  let mut cur_max = t_max
  for i = 0; i < scene.objects.length(); i = i + 1 {
    match intersect_object(scene.objects[i], ray, t_min, cur_max) {
      Some(hit) => {
        cur_max = hit.t
        best = Some(hit)
      }
      None => ()
    }
  }
  best
}

fn visible_between(scene : Scene, a : Vec3, b : Vec3, ignore_a : Int, ignore_b : Int) -> Bool {
  let diff = b.sub(a)
  let dist = diff.norm()
  if dist < 1.0e-5 {
    return true
  }
  let ray : Ray = { orig: a, dir: diff.scale(1.0 / dist) }
  let eps = 1.0e-4
  for i = 0; i < scene.objects.length(); i = i + 1 {
    let oid = scene.objects[i].id
    // Allow ray endpoints to touch their own surfaces without false self-intersection
    let t0 = if oid == ignore_a { 1.5e-3 } else { eps }
    let t1 = if oid == ignore_b { dist - 1.5e-3 } else { dist - eps }
    if t1 <= t0 {
      continue
    }
    match intersect_object(scene.objects[i], ray, t0, t1) {
      Some(_) => return false
      None => ()
    }
  }
  true
}
