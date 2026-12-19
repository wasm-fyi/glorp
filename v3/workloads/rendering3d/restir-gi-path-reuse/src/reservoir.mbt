/// ReSTIR GI Sample Point (Ouyang et al. HPG 2021):
/// Stores visible point (x_v, n_v), secondary bounce sample point (x_s, n_s),
/// outgoing radiance L_o(x_s -> x_v), and source sampling PDF p_q.
pub struct SamplePoint {
  xv : Vec3
  nv : Vec3
  xs : Vec3
  ns : Vec3
  lo : Vec3
  valid : Bool
}

pub fn SamplePoint::empty() -> SamplePoint {
  {
    xv: Vec3::zero(),
    nv: Vec3::new(0.0, 1.0, 0.0),
    xs: Vec3::zero(),
    ns: Vec3::new(0.0, 1.0, 0.0),
    lo: Vec3::zero(),
    valid: false,
  }
}

/// Per-pixel ReSTIR GI Reservoir holding a resampled 1-bounce indirect path.
pub struct GiReservoir {
  mut sample : SamplePoint
  mut w_sum : Double
  mut m : Int
  mut w_ucw : Double
  mut target_pdf : Double
  mut age : Int
}

pub fn GiReservoir::empty() -> GiReservoir {
  {
    sample: SamplePoint::empty(),
    w_sum: 0.0,
    m: 0,
    w_ucw: 0.0,
    target_pdf: 0.0,
    age: 0,
  }
}

pub fn GiReservoir::clone_res(self : GiReservoir) -> GiReservoir {
  {
    sample: self.sample,
    w_sum: self.w_sum,
    m: self.m,
    w_ucw: self.w_ucw,
    target_pdf: self.target_pdf,
    age: self.age,
  }
}

/// Evaluate ReSTIR GI target function p_hat_r(x_s) = luminance(L_o * f_r(x_v) * cos(theta_r)).
pub fn eval_gi_target_pdf(
  xv : Vec3,
  nv : Vec3,
  albedo : Vec3,
  sample : SamplePoint,
) -> Double {
  if !sample.valid {
    return 0.0
  }
  let to_s = sample.xs.sub(xv)
  let d2 = to_s.len_sq()
  if d2 < 1.0e-5 {
    return 0.0
  }
  let dir = to_s.scale(1.0 / d2.sqrt())
  let cos_v = nv.dot(dir)
  if cos_v <= 1.0e-4 {
    return 0.0
  }
  let cos_s = sample.ns.dot(dir.neg())
  if cos_s <= 1.0e-4 {
    return 0.0
  }
  let contrib = sample.lo.mul(albedo).scale(INV_PI * cos_v)
  max_d(contrib.luminance(), 0.0)
}

/// Compute ReSTIR GI solid-angle Jacobian determinant |J_{q -> r}| for shifting
/// sample point x_s from neighbor visible point x_v^q to target point x_v^r.
pub fn compute_shift_jacobian(
  target_xv : Vec3,
  sample : SamplePoint,
) -> Double raise GiError {
  if !sample.valid {
    raise SingularJacobian
  }
  let vec_q = sample.xv.sub(sample.xs)
  let vec_r = target_xv.sub(sample.xs)
  let d2_q = vec_q.len_sq()
  let d2_r = vec_r.len_sq()
  if d2_q < 1.0e-5 || d2_r < 1.0e-5 {
    raise SingularJacobian
  }
  let cos_q = sample.ns.dot(vec_q.scale(1.0 / d2_q.sqrt()))
  let cos_r = sample.ns.dot(vec_r.scale(1.0 / d2_r.sqrt()))
  if cos_q <= 1.0e-3 || cos_r <= 1.0e-3 {
    raise SingularJacobian
  }
  let jac = (cos_r / cos_q) * (d2_q / d2_r)
  if jac < 0.04 || jac > 25.0 {
    raise SingularJacobian
  }
  jac
}

pub fn GiReservoir::update_sample(
  self : GiReservoir,
  s : SamplePoint,
  weight : Double,
  p_hat : Double,
  rng : Pcg32,
) -> Unit {
  self.m = self.m + 1
  if weight <= 0.0 {
    return
  }
  self.w_sum = self.w_sum + weight
  if !self.sample.valid || rng.next_f64() * self.w_sum < weight {
    self.sample = s
    self.target_pdf = p_hat
  }
}

pub fn GiReservoir::finalize_w(self : GiReservoir) -> Unit {
  if self.sample.valid && self.m > 0 && self.target_pdf > 1.0e-8 {
    self.w_ucw = (self.w_sum / self.m.to_double()) / self.target_pdf
  } else {
    self.w_ucw = 0.0
  }
}

/// Merge a shifted neighbor reservoir into `self` with Jacobian solid-angle correction and MIS weight.
pub fn GiReservoir::merge_shifted(
  self : GiReservoir,
  other : GiReservoir,
  target_xv : Vec3,
  target_nv : Vec3,
  target_albedo : Vec3,
  mis_weight : Double,
  jacobian : Double,
  rng : Pcg32,
) -> Unit {
  if !other.sample.valid || other.w_ucw <= 0.0 || mis_weight <= 0.0 || jacobian <= 0.0 {
    return
  }
  let p_hat_curr = eval_gi_target_pdf(target_xv, target_nv, target_albedo, other.sample)
  if p_hat_curr <= 1.0e-8 {
    return
  }
  // ReSTIR GI shifted weight: m_i * p_hat_r(x_s) / |J_{q->r}| * W_q
  let eff_p_hat = p_hat_curr / jacobian
  let w = mis_weight * eff_p_hat * other.w_ucw
  if w <= 0.0 {
    return
  }
  self.w_sum = self.w_sum + w
  if !self.sample.valid || rng.next_f64() * self.w_sum < w {
    // Re-anchor sample visible point to current surface for subsequent spatial/temporal hops
    self.sample = {
      xv: target_xv,
      nv: target_nv,
      xs: other.sample.xs,
      ns: other.sample.ns,
      lo: other.sample.lo,
      valid: true,
    }
    self.target_pdf = p_hat_curr
    self.age = other.age
  }
}
