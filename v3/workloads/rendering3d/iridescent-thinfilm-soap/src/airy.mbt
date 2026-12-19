// Belcour & Barla (2017) Airy-Summation Thin-Film Interference BRDF

let pi : Double = 3.14159265358979323846

struct Vec3 {
  x : Double
  y : Double
  z : Double
}

fn Vec3::new(x : Double, y : Double, z : Double) -> Vec3 {
  { x, y, z }
}

fn Vec3::zero() -> Vec3 {
  { x: 0.0, y: 0.0, z: 0.0 }
}

fn Vec3::splat(v : Double) -> Vec3 {
  { x: v, y: v, z: v }
}

fn Vec3::add(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x + o.x, y: self.y + o.y, z: self.z + o.z }
}

fn Vec3::sub(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x - o.x, y: self.y - o.y, z: self.z - o.z }
}

fn Vec3::mul(self : Vec3, o : Vec3) -> Vec3 {
  { x: self.x * o.x, y: self.y * o.y, z: self.z * o.z }
}

fn Vec3::scale(self : Vec3, s : Double) -> Vec3 {
  { x: self.x * s, y: self.y * s, z: self.z * s }
}

fn Vec3::neg(self : Vec3) -> Vec3 {
  { x: -self.x, y: -self.y, z: -self.z }
}

fn Vec3::dot(self : Vec3, o : Vec3) -> Double {
  self.x * o.x + self.y * o.y + self.z * o.z
}

fn Vec3::cross(self : Vec3, o : Vec3) -> Vec3 {
  {
    x: self.y * o.z - self.z * o.y,
    y: self.z * o.x - self.x * o.z,
    z: self.x * o.y - self.y * o.x,
  }
}

fn Vec3::normalize(self : Vec3) -> Vec3 {
  let l = self.dot(self).sqrt()
  if l > 1.0e-12 { self.scale(1.0 / l) } else { { x: 0.0, y: 1.0, z: 0.0 } }
}

fn clamp_d(x : Double, lo : Double, hi : Double) -> Double {
  if x < lo { lo } else if x > hi { hi } else { x }
}

fn max_d(a : Double, b : Double) -> Double {
  if a > b { a } else { b }
}

// Belcour (2017) analytical spectral sensitivity integral in XYZ space (Fourier transform of Gaussian CIE fits)
fn eval_sensitivity(opd : Double, shift_s : Double, shift_p : Double) -> (Vec3, Vec3) {
  let phase_s = 2.0 * pi * opd + shift_s
  let phase_p = 2.0 * pi * opd + shift_p

  // CIE XYZ Gaussian lobe centers (um^-1) & variances (Belcour Supplemental Table 1)
  let val_xyz = fn(ph : Double) -> Vec3 {
    let a = Vec3::new(0.896, 0.999, 0.779)
    let b = Vec3::new(1.805, 1.806, 2.238)
    let c = Vec3::new(0.055, 0.029, 0.041)
    let opd_um = opd * 1.0e-3
    let env_x = @math.exp(-c.x * opd_um * opd_um)
    let env_y = @math.exp(-c.y * opd_um * opd_um)
    let env_z = @math.exp(-c.z * opd_um * opd_um)
    let vx = a.x * env_x * @math.cos(b.x * opd_um + ph)
    let vy = a.y * env_y * @math.cos(b.y * opd_um + ph)
    let vz = a.z * env_z * @math.cos(b.z * opd_um + ph)
    // Convert XYZ sensitivity to linear sRGB
    let r =  3.2404542 * vx - 1.5371385 * vy - 0.4985314 * vz
    let g = -0.9692660 * vx + 1.8760108 * vy + 0.0415560 * vz
    let bl = 0.0556434 * vx - 0.2040259 * vy + 1.0572252 * vz
    Vec3::new(r, g, bl)
  }

  (val_xyz(phase_s), val_xyz(phase_p))
}

// Dielectric Fresnel amplitude (r_s, r_p) and phase shift (phi_s, phi_p) at interface (n1 -> n2)
fn fresnel_dielectric_phase(cos_t1 : Double, n1 : Double, n2 : Double) -> (Double, Double, Double, Double) {
  let eta = n1 / n2
  let sin2_t2 = eta * eta * max_d(0.0, 1.0 - cos_t1 * cos_t1)
  if sin2_t2 >= 1.0 {
    // Total internal reflection phase shift
    let root = (sin2_t2 - 1.0).sqrt()
    let phi_s = 2.0 * @math.atan2(-eta * eta * root, n1 * cos_t1)
    let phi_p = 2.0 * @math.atan2(-root, n1 * cos_t1)
    return (1.0, 1.0, phi_s, phi_p)
  }
  let cos_t2 = max_d(0.0, 1.0 - sin2_t2).sqrt()
  let rs = (n1 * cos_t1 - n2 * cos_t2) / max_d(n1 * cos_t1 + n2 * cos_t2, 1.0e-8)
  let rp = (n2 * cos_t1 - n1 * cos_t2) / max_d(n2 * cos_t1 + n1 * cos_t2, 1.0e-8)
  let phi_s = if rs < 0.0 { pi } else { 0.0 }
  let phi_p = if rp < 0.0 { pi } else { 0.0 }
  let r_abs_s = if rs < 0.0 { -rs } else { rs }
  let r_abs_p = if rp < 0.0 { -rp } else { rp }
  (r_abs_s, r_abs_p, phi_s, phi_p)
}

// Dielectric -> Conductor Fresnel amplitude & phase shift (complex base n3 + i*k3)
fn fresnel_conductor_phase(cos_t2 : Double, n2 : Double, n3 : Double, k3 : Double) -> (Double, Double, Double, Double) {
  if k3 <= 1.0e-5 {
    return fresnel_dielectric_phase(cos_t2, n2, n3)
  }
  let sin2 = max_d(0.0, 1.0 - cos_t2 * cos_t2)
  let a = n3 * n3 - k3 * k3 - n2 * n2 * sin2
  let b2 = max_d(0.0, a * a + 4.0 * n3 * n3 * k3 * k3).sqrt()
  let u = (0.5 * max_d(0.0, b2 + a)).sqrt()
  let v = (0.5 * max_d(0.0, b2 - a)).sqrt()

  let n2c = n2 * cos_t2
  let rs_num = (n2c - u) * (n2c - u) + v * v
  let rs_den = max_d((n2c + u) * (n2c + u) + v * v, 1.0e-8)
  let rs = (rs_num / rs_den).sqrt()
  let phi_s = @math.atan2(2.0 * n2c * v, u * u + v * v - n2c * n2c)

  let n3_2 = n3 * n3 - k3 * k3
  let k3_2 = 2.0 * n3 * k3
  let p_re = n3_2 * cos_t2 - n2 * u
  let p_im = k3_2 * cos_t2 - n2 * v
  let q_re = n3_2 * cos_t2 + n2 * u
  let q_im = k3_2 * cos_t2 + n2 * v
  let rp = ((p_re * p_re + p_im * p_im) / max_d(q_re * q_re + q_im * q_im, 1.0e-8)).sqrt()
  let phi_p = @math.atan2(p_im * q_re - p_re * q_im, p_re * q_re + p_im * q_im)

  (clamp_d(rs, 0.0, 1.0), clamp_d(rp, 0.0, 1.0), phi_s, phi_p)
}

// Evaluate Belcour Airy-summation thin-film interference reflectance RGB
fn eval_airy_thinfilm(
  cos_theta_i : Double,
  film_ior : Double,
  thickness_nm : Double,
  base_eta : Double,
  base_k : Double,
) -> Vec3 {
  let cos_i = clamp_d(cos_theta_i, 1.0e-4, 1.0)
  let sin2_t = max_d(0.0, 1.0 - cos_i * cos_i) / (film_ior * film_ior)
  let cos_t = max_d(1.0e-4, (1.0 - sin2_t).sqrt())

  // Optical path difference (nm -> phase scaled to reference 550nm)
  let opd = 2.0 * film_ior * thickness_nm * cos_t
  let d_norm = opd / 550.0

  // Interface 1->2 (air n1=1.0 -> film n2=film_ior), reverse phase phi21
  let (r12_s, r12_p, phi12_s, phi12_p) = fresnel_dielectric_phase(cos_i, 1.0, film_ior)
  let phi21_s = pi - phi12_s
  let phi21_p = pi - phi12_p

  // Interface 2->3 (film n2 -> base n3 + i*k3)
  let (r23_s, r23_p, phi23_s, phi23_p) = fresnel_conductor_phase(cos_t, film_ior, base_eta, base_k)

  let rr12_s = r12_s * r12_s
  let rr12_p = r12_p * r12_p
  let rr23_s = r23_s * r23_s
  let rr23_p = r23_p * r23_p

  let tt12_s = 1.0 - rr12_s
  let tt12_p = 1.0 - rr12_p

  // DC Airy energy term (m = 0)
  let r_star_s = (rr12_s * rr23_s).sqrt()
  let r_star_p = (rr12_p * rr23_p).sqrt()
  let c0_s = rr12_s + (tt12_s * tt12_s * rr23_s) / max_d(1.0 - rr12_s * rr23_s, 1.0e-5)
  let c0_p = rr12_p + (tt12_p * tt12_p * rr23_p) / max_d(1.0 - rr12_p * rr23_p, 1.0e-5)

  let mut sum_s = Vec3::splat(c0_s)
  let mut sum_p = Vec3::splat(c0_p)

  let shift_s = phi21_s + phi23_s
  let shift_p = phi21_p + phi23_p

  // Truncated 3-order Airy interference harmonic summation (m = 1, 2, 3)
  let mut pow_rs = 1.0
  let mut pow_rp = 1.0
  for m = 1; m <= 3; m = m + 1 {
    pow_rs = pow_rs * r_star_s
    pow_rp = pow_rp * r_star_p
    let cm_s = 2.0 * (tt12_s * tt12_s * rr23_s / max_d(r_star_s * (1.0 - rr12_s * rr23_s), 1.0e-5)) * pow_rs
    let cm_p = 2.0 * (tt12_p * tt12_p * rr23_p / max_d(r_star_p * (1.0 - rr12_p * rr23_p), 1.0e-5)) * pow_rp

    let m_f = m.to_double()
    let (sens_s, sens_p) = eval_sensitivity(d_norm * m_f * 100.0, shift_s * m_f, shift_p * m_f)
    sum_s = sum_s.add(sens_s.scale(cm_s * 0.45))
    sum_p = sum_p.add(sens_p.scale(cm_p * 0.45))
  }

  let avg = sum_s.add(sum_p).scale(0.5)
  Vec3::new(clamp_d(avg.x, 0.0, 1.0), clamp_d(avg.y, 0.0, 1.0), clamp_d(avg.z, 0.0, 1.0))
}

// GGX Microfacet D * G2 / (4 * NoV * NoL)
fn ggx_specular_brdf(n : Vec3, v : Vec3, l : Vec3, alpha : Double, film_ior : Double, thick_nm : Double, eta : Double, k : Double) -> Vec3 {
  let nov = max_d(n.dot(v), 1.0e-4)
  let nol = max_d(n.dot(l), 0.0)
  if nol <= 0.0 {
    return Vec3::zero()
  }
  let h = v.add(l).normalize()
  let noh = max_d(n.dot(h), 0.0)
  let voh = max_d(v.dot(h), 1.0e-4)

  let a2 = alpha * alpha
  let d_den = noh * noh * (a2 - 1.0) + 1.0
  let d = a2 / max_d(pi * d_den * d_den, 1.0e-7)

  let gv = nol * (nov * nov * (1.0 - a2) + a2).sqrt()
  let gl = nov * (nol * nol * (1.0 - a2) + a2).sqrt()
  let vis = 0.5 / max_d(gv + gl, 1.0e-6)

  let fres = eval_airy_thinfilm(voh, film_ior, thick_nm, eta, k)
  fres.scale(d * vis * nol)
}
