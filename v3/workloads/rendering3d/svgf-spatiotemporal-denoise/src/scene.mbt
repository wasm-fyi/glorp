/// Animated 3D Cornell-style scene + camera reprojection for SVGF denoising.

pub struct Camera {
  eye : Vec3
  forward : Vec3
  right : Vec3
  up : Vec3
  fov_scale : Double
  aspect : Double
  width : Int
  height : Int
}

pub fn Camera::for_frame(frame : Int, width : Int, height : Int) -> Camera {
  let t = frame.to_double() * 0.18
  let eye = Vec3::new(0.32 * sin_d(t), 1.45 + 0.05 * cos_d(t), 3.65 - 0.12 * t)
  let target = Vec3::new(0.0, 1.0, -1.6)
  let forward = target.sub(eye).norm()
  let right = forward.cross(Vec3::new(0.0, 1.0, 0.0)).norm()
  let up = right.cross(forward).norm()
  {
    eye,
    forward,
    right,
    up,
    fov_scale: 0.72,
    aspect: width.to_double() / height.to_double(),
    width,
    height,
  }
}

pub fn Camera::ray_dir(self : Camera, px : Int, py : Int, jx : Double, jy : Double) -> Vec3 {
  let ndc_x = (2.0 * (px.to_double() + jx) / self.width.to_double() - 1.0) * self.aspect
  let ndc_y = 1.0 - 2.0 * (py.to_double() + jy) / self.height.to_double()
  self.forward
    .add(self.right.scale(ndc_x * self.fov_scale))
    .add(self.up.scale(ndc_y * self.fov_scale))
    .norm()
}

pub fn Camera::project_uv(self : Camera, world_p : Vec3) -> (Double, Double) {
  let rel = world_p.sub(self.eye)
  let z = rel.dot(self.forward)
  if z <= 1.0e-4 {
    return (-10.0, -10.0)
  }
  let ndc_x = rel.dot(self.right) / (z * self.fov_scale * self.aspect)
  let ndc_y = rel.dot(self.up) / (z * self.fov_scale)
  let u = (ndc_x + 1.0) * 0.5 * self.width.to_double()
  let v = (1.0 - ndc_y) * 0.5 * self.height.to_double()
  (u, v)
}

pub struct SpherePrim {
  center : Vec3
  radius : Double
  mesh_id : Int
  albedo : Vec3
  emission : Vec3
}

pub struct BoxPrim {
  bmin : Vec3
  bmax : Vec3
  mesh_id : Int
  albedo : Vec3
  emission : Vec3
}

pub struct Scene {
  spheres : Array[SpherePrim]
  boxes : Array[BoxPrim]
  light_pos : Vec3
  light_radius : Double
  light_emit : Vec3
}

pub fn Scene::build(frame : Int) -> Scene {
  let t = frame.to_double() * 0.22
  let spheres : Array[SpherePrim] = [
    {
      center: Vec3::new(-0.68, 0.55, -1.45),
      radius: 0.55,
      mesh_id: 1,
      albedo: Vec3::new(0.88, 0.34, 0.26),
      emission: Vec3::zero(),
    },
    {
      center: Vec3::new(0.65, 0.62 + 0.08 * sin_d(t), -1.85),
      radius: 0.62,
      mesh_id: 2,
      albedo: Vec3::new(0.32, 0.72, 0.88),
      emission: Vec3::zero(),
    },
    {
      center: Vec3::new(0.05, 0.32, -0.82),
      radius: 0.32,
      mesh_id: 3,
      albedo: Vec3::new(0.86, 0.82, 0.52),
      emission: Vec3::zero(),
    },
  ]

  let boxes : Array[BoxPrim] = [
    // Floor
    {
      bmin: Vec3::new(-2.4, -0.2, -3.5),
      bmax: Vec3::new(2.4, 0.0, 0.8),
      mesh_id: 10,
      albedo: Vec3::new(0.75, 0.73, 0.70),
      emission: Vec3::zero(),
    },
    // Ceiling
    {
      bmin: Vec3::new(-2.4, 2.7, -3.5),
      bmax: Vec3::new(2.4, 2.9, 0.8),
      mesh_id: 11,
      albedo: Vec3::new(0.76, 0.75, 0.74),
      emission: Vec3::zero(),
    },
    // Back wall
    {
      bmin: Vec3::new(-2.4, 0.0, -3.6),
      bmax: Vec3::new(2.4, 2.7, -3.4),
      mesh_id: 12,
      albedo: Vec3::new(0.74, 0.73, 0.70),
      emission: Vec3::zero(),
    },
    // Left red wall
    {
      bmin: Vec3::new(-2.5, 0.0, -3.5),
      bmax: Vec3::new(-2.3, 2.7, 0.8),
      mesh_id: 13,
      albedo: Vec3::new(0.82, 0.22, 0.20),
      emission: Vec3::zero(),
    },
    // Right green wall
    {
      bmin: Vec3::new(2.3, 0.0, -3.5),
      bmax: Vec3::new(2.5, 2.7, 0.8),
      mesh_id: 14,
      albedo: Vec3::new(0.22, 0.78, 0.28),
      emission: Vec3::zero(),
    },
    // Tall pillar
    {
      bmin: Vec3::new(-1.45, 0.0, -2.65),
      bmax: Vec3::new(-0.85, 1.45, -2.05),
      mesh_id: 15,
      albedo: Vec3::new(0.80, 0.78, 0.72),
      emission: Vec3::zero(),
    },
  ]

  {
    spheres,
    boxes,
    light_pos: Vec3::new(0.25 * sin_d(t), 2.52, -1.65),
    light_radius: 0.42,
    light_emit: Vec3::new(14.0, 12.5, 10.5),
  }
}

pub struct HitInfo {
  hit : Bool
  t : Double
  pos : Vec3
  normal : Vec3
  albedo : Vec3
  emission : Vec3
  mesh_id : Int
}

pub fn Scene::trace(self : Scene, orig : Vec3, dir : Vec3, t_max : Double) -> HitInfo {
  let mut best_t = t_max
  let mut best_n = Vec3::new(0.0, 1.0, 0.0)
  let mut best_alb = Vec3::zero()
  let mut best_emit = Vec3::zero()
  let mut best_id = -1

  // Light disk sphere proxy
  let oc_l = orig.sub(self.light_pos)
  let b_l = oc_l.dot(dir)
  let c_l = oc_l.dot(oc_l) - self.light_radius * self.light_radius * 0.25
  let disc_l = b_l * b_l - c_l
  if disc_l > 0.0 {
    let t = -b_l - disc_l.sqrt()
    if t > 1.0e-4 && t < best_t {
      best_t = t
      best_n = orig.add(dir.scale(t)).sub(self.light_pos).norm()
      best_alb = Vec3::zero()
      best_emit = self.light_emit
      best_id = 99
    }
  }

  for i = 0; i < self.spheres.length(); i = i + 1 {
    let s = self.spheres[i]
    let oc = orig.sub(s.center)
    let b = oc.dot(dir)
    let c = oc.dot(oc) - s.radius * s.radius
    let disc = b * b - c
    if disc > 0.0 {
      let sq = disc.sqrt()
      let mut t = -b - sq
      if t <= 1.0e-4 {
        t = -b + sq
      }
      if t > 1.0e-4 && t < best_t {
        best_t = t
        best_n = orig.add(dir.scale(t)).sub(s.center).norm()
        best_alb = s.albedo
        best_emit = s.emission
        best_id = s.mesh_id
      }
    }
  }

  for i = 0; i < self.boxes.length(); i = i + 1 {
    let bx = self.boxes[i]
    let mut tmin = 1.0e-4
    let mut tmax = best_t
    let mut hit_axis = 0
    let mut hit_sign = 1.0

    let test_axis = fn(o : Double, d : Double, mn : Double, mx : Double, ax : Int) -> Bool {
      if abs_d(d) < 1.0e-9 {
        o >= mn && o <= mx
      } else {
        let inv = 1.0 / d
        let mut t1 = (mn - o) * inv
        let mut t2 = (mx - o) * inv
        let mut sgn = -1.0
        if t1 > t2 {
          let tmp = t1
          t1 = t2
          t2 = tmp
          sgn = 1.0
        }
        if t1 > tmin {
          tmin = t1
          hit_axis = ax
          hit_sign = sgn
        }
        if t2 < tmax {
          tmax = t2
        }
        tmin <= tmax
      }
    }

    if test_axis(orig.x, dir.x, bx.bmin.x, bx.bmax.x, 0) &&
      test_axis(orig.y, dir.y, bx.bmin.y, bx.bmax.y, 1) &&
      test_axis(orig.z, dir.z, bx.bmin.z, bx.bmax.z, 2) {
      if tmin > 1.0e-4 && tmin < best_t {
        best_t = tmin
        best_n = if hit_axis == 0 {
          Vec3::new(hit_sign, 0.0, 0.0)
        } else if hit_axis == 1 {
          Vec3::new(0.0, hit_sign, 0.0)
        } else {
          Vec3::new(0.0, 0.0, hit_sign)
        }
        let p = orig.add(dir.scale(best_t))
        if bx.mesh_id == 10 {
          let cx = ((p.x * 2.0).floor().to_int() + (p.z * 2.0).floor().to_int()) & 1
          best_alb = if cx == 0 {
            Vec3::new(0.82, 0.80, 0.76)
          } else {
            Vec3::new(0.32, 0.34, 0.38)
          }
        } else {
          best_alb = bx.albedo
        }
        best_emit = bx.emission
        best_id = bx.mesh_id
      }
    }
  }

  if best_id >= 0 {
    {
      hit: true,
      t: best_t,
      pos: orig.add(dir.scale(best_t)),
      normal: best_n,
      albedo: best_alb,
      emission: best_emit,
      mesh_id: best_id,
    }
  } else {
    {
      hit: false,
      t: t_max,
      pos: Vec3::zero(),
      normal: Vec3::new(0.0, 1.0, 0.0),
      albedo: Vec3::zero(),
      emission: Vec3::new(0.05, 0.07, 0.12),
      mesh_id: -1,
    }
  }
}
