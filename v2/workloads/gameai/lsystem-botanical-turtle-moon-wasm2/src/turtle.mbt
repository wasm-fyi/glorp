///|
pub(all) struct Vec3 {
  x : Double
  y : Double
  z : Double
}

///|
fn vec3(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

///|
fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

///|
fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

///|
fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

///|
fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

///|
fn Vec3::len(self : Vec3) -> Double {
  self.dot(self).sqrt()
}

///|
fn Vec3::normalize(self : Vec3) -> Vec3 {
  let l = self.len()
  if l < 1.0e-12 {
    vec3(0.0, 1.0, 0.0)
  } else {
    self.scale(1.0 / l)
  }
}

///|
pub(all) struct Quat {
  x : Double
  y : Double
  z : Double
  w : Double
}

///|
fn Quat::identity() -> Quat {
  { x: 0.0, y: 0.0, z: 0.0, w: 1.0 }
}

///|
fn Quat::from_axis_angle(axis : Vec3, angle : Double) -> Quat {
  let half = angle * 0.5
  let s = @math.sin(half)
  let c = @math.cos(half)
  { x: axis.x * s, y: axis.y * s, z: axis.z * s, w: c }
}

///|
fn Quat::mul(self : Quat, o : Quat) -> Quat {
  {
    x: self.w * o.x + self.x * o.w + self.y * o.z - self.z * o.y,
    y: self.w * o.y - self.x * o.z + self.y * o.w + self.z * o.x,
    z: self.w * o.z + self.x * o.y - self.y * o.x + self.z * o.w,
    w: self.w * o.w - self.x * o.x - self.y * o.y - self.z * o.z,
  }
}

///|
fn Quat::normalize(self : Quat) -> Quat {
  let n2 = self.x * self.x + self.y * self.y + self.z * self.z + self.w * self.w
  if n2 < 1.0e-12 {
    Quat::identity()
  } else {
    let inv = 1.0 / n2.sqrt()
    { x: self.x * inv, y: self.y * inv, z: self.z * inv, w: self.w * inv }
  }
}

///|
fn Quat::rotate(self : Quat, v : Vec3) -> Vec3 {
  let qv = vec3(self.x, self.y, self.z)
  let t = qv.cross(v).scale(2.0)
  v.add(t.scale(self.w)).add(qv.cross(t))
}

///|
priv struct TurtleState {
  pos : Vec3
  orient : Quat
  depth : Int
}

///|
pub(all) struct BotanicalMetrics {
  segments : Int
  leaves : Int
  flowers : Int
  max_depth : Int
  total_wood_vol : Double
  total_leaf_area : Double
  bbox_min : Vec3
  bbox_max : Vec3
  centroid : Vec3
  orient_hash : UInt64
}

///|
fn quant_mix(h : UInt64, v : Double) -> UInt64 {
  let q = (v * 100000.0).to_int64().reinterpret_as_uint64()
  (h ^ q) * 1099511628211UL
}

///|
pub fn interpret_turtle(
  symbols : Array[Symbol],
  wind : Vec3,
  tropism_k : Double,
) -> BotanicalMetrics {
  let stack : Array[TurtleState] = []
  let mut pos = vec3(0.0, 0.0, 0.0)
  let mut orient = Quat::identity()
  let mut depth = 0
  let mut max_depth = 0
  let mut segments = 0
  let mut leaves = 0
  let mut flowers = 0
  let mut total_wood_vol = 0.0
  let mut total_leaf_area = 0.0
  let mut bmin = vec3(1.0e9, 1.0e9, 1.0e9)
  let mut bmax = vec3(-1.0e9, -1.0e9, -1.0e9)
  let mut csum = vec3(0.0, 0.0, 0.0)
  let mut ohash = 14695981039346656037UL

  let update_bounds = fn(p : Vec3) {
    if p.x < bmin.x {
      bmin = { ..bmin, x: p.x }
    }
    if p.y < bmin.y {
      bmin = { ..bmin, y: p.y }
    }
    if p.z < bmin.z {
      bmin = { ..bmin, z: p.z }
    }
    if p.x > bmax.x {
      bmax = { ..bmax, x: p.x }
    }
    if p.y > bmax.y {
      bmax = { ..bmax, y: p.y }
    }
    if p.z > bmax.z {
      bmax = { ..bmax, z: p.z }
    }
  }

  for i = 0; i < symbols.length(); i = i + 1 {
    let s = symbols[i]
    match s.kind {
      SymKind::Internode => {
        let len = s.p0
        let rad = s.p1
        // Local +Y is heading, +X is right/left, +Z is up
        let h_dir = orient.rotate(vec3(0.0, 1.0, 0.0))
        // Apply wind & phototropism torque: axis = h_dir x wind
        let torque = h_dir.cross(wind)
        let t_mag = torque.len()
        if t_mag > 1.0e-7 {
          let axis = torque.scale(1.0 / t_mag)
          let bend = tropism_k * t_mag / (1.0 + rad * 6.0)
          let q_bend = Quat::from_axis_angle(axis, bend)
          orient = q_bend.mul(orient).normalize()
        }
        let step_dir = orient.rotate(vec3(0.0, 1.0, 0.0))
        let next_pos = pos.add(step_dir.scale(len))
        update_bounds(pos)
        update_bounds(next_pos)
        csum = csum.add(next_pos)
        segments += 1
        // Frustum volume (tapered tip r2 = 0.85 * rad)
        let r2 = rad * 0.85
        total_wood_vol += @math.PI * len * (rad * rad + rad * r2 + r2 * r2) / 3.0
        pos = next_pos
        ohash = quant_mix(ohash, pos.x)
        ohash = quant_mix(ohash, pos.y)
        ohash = quant_mix(ohash, pos.z)
      }
      SymKind::Leaf => {
        leaves += 1
        total_leaf_area += s.p0 * s.p0 * 0.65
        update_bounds(pos)
      }
      SymKind::Flower => {
        flowers += 1
        total_leaf_area += s.p0 * 0.08
        update_bounds(pos)
      }
      SymKind::Push => {
        stack.push({ pos, orient, depth })
        depth += 1
        if depth > max_depth {
          max_depth = depth
        }
      }
      SymKind::Pop => {
        match stack.pop() {
          Some(st) => {
            pos = st.pos
            orient = st.orient
            depth = st.depth
          }
          None => ()
        }
      }
      SymKind::YawPlus => {
        let q = Quat::from_axis_angle(vec3(0.0, 0.0, 1.0), s.p0)
        orient = orient.mul(q).normalize()
      }
      SymKind::YawMinus => {
        let q = Quat::from_axis_angle(vec3(0.0, 0.0, 1.0), -s.p0)
        orient = orient.mul(q).normalize()
      }
      SymKind::PitchUp => {
        let q = Quat::from_axis_angle(vec3(1.0, 0.0, 0.0), s.p0)
        orient = orient.mul(q).normalize()
      }
      SymKind::PitchDown => {
        let q = Quat::from_axis_angle(vec3(1.0, 0.0, 0.0), -s.p0)
        orient = orient.mul(q).normalize()
      }
      SymKind::RollRight => {
        let q = Quat::from_axis_angle(vec3(0.0, 1.0, 0.0), s.p0)
        orient = orient.mul(q).normalize()
      }
      SymKind::RollLeft => {
        let q = Quat::from_axis_angle(vec3(0.0, 1.0, 0.0), -s.p0)
        orient = orient.mul(q).normalize()
      }
      SymKind::Apex | SymKind::Auxin => ()
    }
  }

  let centroid = if segments > 0 {
    csum.scale(1.0 / segments.to_double())
  } else {
    vec3(0.0, 0.0, 0.0)
  }

  {
    segments,
    leaves,
    flowers,
    max_depth,
    total_wood_vol,
    total_leaf_area,
    bbox_min: bmin,
    bbox_max: bmax,
    centroid,
    orient_hash: ohash,
  }
}
