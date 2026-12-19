// Chiang et al. (2016) / Marschner Physically Based Hair BSDF (R, TT, TRT Lobes)

struct HairMaterial {
  beta_m : Double      // Longitudinal roughness
  beta_n : Double      // Azimuthal roughness
  alpha_deg : Double   // Cuticle tilt angle (typically -2 deg)
  eta : Double         // Keratin IOR (~1.55)
  sigma_a : Vec3       // Melanin Beer-Lambert absorption coefficient
  v0 : Double          // Longitudinal variance for R
  v1 : Double          // Longitudinal variance for TT
  v2 : Double          // Longitudinal variance for TRT
  s : Double           // Logistic azimuthal scale factor
  sin2k_alpha : Array[Double]
  cos2k_alpha : Array[Double]
}

fn HairMaterial::new(beta_m : Double, beta_n : Double, alpha_deg : Double, eta : Double, eumelanin : Double, pheomelanin : Double) -> HairMaterial {
  // Chiang Eq (8): variance mapping from perceptual roughness beta_m
  let bm = clamp_d(beta_m, 0.04, 1.0)
  let t0 = 0.726 * bm + 0.812 * bm * bm + 3.7 * @math.pow(bm, 20.0)
  let v0 = t0 * t0
  let v1 = 0.25 * v0
  let v2 = 4.0 * v0

  // Chiang Eq (12): logistic scale s from azimuthal roughness beta_n
  let bn = clamp_d(beta_n, 0.04, 1.0)
  let s = 0.626657069 * (0.265 * bn + 1.194 * bn * bn + 5.372 * @math.pow(bn, 22.0))

  // Melanin absorption sigma_a (Chiang / d'Eon 2011 coefficients)
  let eu = Vec3::new(0.419, 0.697, 1.370).scale(eumelanin)
  let pheo = Vec3::new(0.187, 0.400, 1.050).scale(pheomelanin)
  let sigma_a = eu.add(pheo)

  let a_rad = alpha_deg * pi / 180.0
  let sin2k = [
    @math.sin(a_rad),
    @math.sin(2.0 * a_rad),
    @math.sin(4.0 * a_rad),
  ]
  let cos2k = [
    @math.cos(a_rad),
    @math.cos(2.0 * a_rad),
    @math.cos(4.0 * a_rad),
  ]

  {
    beta_m: bm,
    beta_n: bn,
    alpha_deg,
    eta,
    sigma_a,
    v0,
    v1,
    v2,
    s,
    sin2k_alpha: sin2k,
    cos2k_alpha: cos2k,
  }
}

fn dielectric_fresnel(cos_i_in : Double, eta_i_in : Double, eta_t_in : Double) -> Double {
  let mut cos_i = clamp_d(cos_i_in, -1.0, 1.0)
  let mut eta_i = eta_i_in
  let mut eta_t = eta_t_in
  if cos_i < 0.0 {
    let tmp = eta_i
    eta_i = eta_t
    eta_t = tmp
    cos_i = -cos_i
  }
  let sin_t = (eta_i / eta_t) * max_d(0.0, 1.0 - cos_i * cos_i).sqrt()
  if sin_t >= 1.0 {
    return 1.0
  }
  let cos_t = max_d(0.0, 1.0 - sin_t * sin_t).sqrt()
  let r_par = (eta_t * cos_i - eta_i * cos_t) / max_d(eta_t * cos_i + eta_i * cos_t, 1.0e-8)
  let r_perp = (eta_i * cos_i - eta_t * cos_t) / max_d(eta_i * cos_i + eta_t * cos_t, 1.0e-8)
  clamp_d(0.5 * (r_par * r_par + r_perp * r_perp), 0.0, 1.0)
}

// Longitudinal scattering function Mp(cos_theta_i, sin_theta_i, cos_theta_o, sin_theta_o, v)
fn chiang_mp(cos_ti : Double, sin_ti : Double, cos_to : Double, sin_to : Double, v : Double) -> Double {
  let a = cos_ti * cos_to / v
  let b = sin_ti * sin_to / v
  if v <= 0.1 {
    @math.exp(log_bessel_i0(a) - b - 1.0 / v + 0.6931 + @math.ln(1.0 / (2.0 * v)))
  } else {
    (@math.exp(-b) * bessel_i0(a)) / max_d(2.0 * v * @math.sinh(1.0 / v), 1.0e-12)
  }
}

fn logistic_cdf(x : Double, s : Double) -> Double {
  1.0 / (1.0 + @math.exp(-clamp_d(x / s, -40.0, 40.0)))
}

fn logistic_pdf(x : Double, s : Double) -> Double {
  let ax = abs_d(x)
  let e = @math.exp(-clamp_d(ax / s, 0.0, 40.0))
  e / (s * (1.0 + e) * (1.0 + e))
}

// Trimmed logistic azimuthal distribution Np over [-pi, pi]
fn trimmed_logistic(x : Double, s : Double, a : Double, b : Double) -> Double {
  logistic_pdf(x, s) / max_d(logistic_cdf(b, s) - logistic_cdf(a, s), 1.0e-8)
}

// Wrap delta-phi into [-pi, pi]
fn wrap_phi(phi_in : Double) -> Double {
  let mut p = phi_in
  while p > pi {
    p = p - 2.0 * pi
  }
  while p < -pi {
    p = p + 2.0 * pi
  }
  p
}

// Marschner exitant azimuthal angle Phi(p, gamma_i, gamma_t)
fn marschner_phi(p : Int, gamma_o : Double, gamma_t : Double) -> Double {
  2.0 * p.to_double() * gamma_t - 2.0 * gamma_o + p.to_double() * pi
}

fn chiang_np(phi : Double, p : Int, s : Double, gamma_o : Double, gamma_t : Double) -> Double {
  let dphi = wrap_phi(phi - marschner_phi(p, gamma_o, gamma_t))
  trimmed_logistic(dphi, s, -pi, pi)
}

// Attenuation Ap(p, cos_theta_o, eta, h, sigma_a) for p = 0 (R), 1 (TT), 2 (TRT)
fn chiang_ap(cos_to : Double, eta : Double, h : Double, sigma_a : Vec3) -> (Vec3, Vec3, Vec3) {
  let cos_gamma_o = max_d(0.0, 1.0 - h * h).sqrt()
  let cos_theta = cos_to * cos_gamma_o
  let f = dielectric_fresnel(cos_theta, 1.0, eta)

  // Bravais effective refractive index eta' = sqrt(eta^2 - sin^2(theta_o)) / cos(theta_o)
  let sin2_to = max_d(0.0, 1.0 - cos_to * cos_to)
  let eta_p = max_d(1.0, (eta * eta - sin2_to).sqrt()) / max_d(cos_to, 1.0e-4)
  let sin_gamma_t = clamp_d(h / eta_p, -1.0, 1.0)
  let cos_gamma_t = max_d(0.0, 1.0 - sin_gamma_t * sin_gamma_t).sqrt()

  // Beer-Lambert internal absorption T = exp(-2 * sigma_a * cos(gamma_t) / cos(theta_t))
  let cos_theta_t = max_d(1.0e-4, (1.0 - sin2_to / (eta * eta)).sqrt())
  let len_factor = 2.0 * cos_gamma_t / cos_theta_t
  let t_trans = Vec3::new(
    @math.exp(-sigma_a.x * len_factor),
    @math.exp(-sigma_a.y * len_factor),
    @math.exp(-sigma_a.z * len_factor),
  )

  // p = 0 (R): surface reflection
  let ap0 = Vec3::splat(f)
  // p = 1 (TT): transmitted twice through fiber cross-section
  let ap1 = t_trans.scale((1.0 - f) * (1.0 - f))
  // p = 2 (TRT): internal reflection + double absorption
  let ap2 = ap1.mul(t_trans).scale(f)

  (ap0, ap1, ap2)
}

// Evaluate full Chiang hair BSDF f_hair(wi_local, wo_local, h)
// Local hair frame: x = hair tangent U, y = normal axis, z = binormal
fn eval_chiang_bsdf(mat : HairMaterial, wi : Vec3, wo : Vec3, h : Double) -> Vec3 {
  let sin_ti = clamp_d(wi.x, -0.999, 0.999)
  let cos_ti = sin_from_cos(sin_ti)
  let sin_to = clamp_d(wo.x, -0.999, 0.999)
  let cos_to = sin_from_cos(sin_to)

  let phi_i = @math.atan2(wi.z, wi.y)
  let phi_o = @math.atan2(wo.z, wo.y)
  let phi = phi_o - phi_i

  let gamma_o = @math.asin(clamp_d(h, -0.999, 0.999))
  let sin2_to = max_d(0.0, 1.0 - cos_to * cos_to)
  let eta_p = max_d(1.0, (mat.eta * mat.eta - sin2_to).sqrt()) / max_d(cos_to, 1.0e-4)
  let gamma_t = @math.asin(clamp_d(h / eta_p, -0.999, 0.999))

  let (ap0, ap1, ap2) = chiang_ap(cos_to, mat.eta, h, mat.sigma_a)

  // Cuticle-tilted longitudinal angles for p = 0, 1, 2
  let sin_t0 = sin_ti * mat.cos2k_alpha[1] - cos_ti * mat.sin2k_alpha[1]
  let cos_t0 = cos_ti * mat.cos2k_alpha[1] + sin_ti * mat.sin2k_alpha[1]
  let mp0 = chiang_mp(cos_t0, sin_t0, cos_to, sin_to, mat.v0)
  let np0 = chiang_np(phi, 0, mat.s, gamma_o, gamma_t)

  let sin_t1 = sin_ti * mat.cos2k_alpha[0] + cos_ti * mat.sin2k_alpha[0]
  let cos_t1 = cos_ti * mat.cos2k_alpha[0] - sin_ti * mat.sin2k_alpha[0]
  let mp1 = chiang_mp(cos_t1, sin_t1, cos_to, sin_to, mat.v1)
  let np1 = chiang_np(phi, 1, mat.s, gamma_o, gamma_t)

  let sin_t2 = sin_ti * mat.cos2k_alpha[2] + cos_ti * mat.sin2k_alpha[2]
  let cos_t2 = cos_ti * mat.cos2k_alpha[2] - sin_ti * mat.sin2k_alpha[2]
  let mp2 = chiang_mp(cos_t2, sin_t2, cos_to, sin_to, mat.v2)
  let np2 = chiang_np(phi, 2, mat.s, gamma_o, gamma_t)

  let f0 = ap0.scale(mp0 * np0)
  let f1 = ap1.scale(mp1 * np1)
  let f2 = ap2.scale(mp2 * np2)
  f0.add(f1).add(f2)
}
