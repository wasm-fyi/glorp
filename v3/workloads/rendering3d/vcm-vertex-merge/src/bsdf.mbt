/// WasmGC algebraic BSDF representation supporting Diffuse, Glossy Phong, Mirror, and Dielectric Glass.
pub enum BsdfKind {
  Diffuse(Vec3)
  Glossy(Vec3, Vec3, Int)    // diffuse_albedo, specular_albedo, phong_exp
  Mirror(Vec3)
  Dielectric(Double, Vec3)   // ior, tint
  Emissive(Vec3)
}

pub struct BsdfEval {
  f : Vec3
  fwd_pdf_w : Double
  rev_pdf_w : Double
}

pub struct BsdfSample {
  wi : Vec3
  f : Vec3
  cos_theta : Double
  pdf_w : Double
  rev_pdf_w : Double
  is_delta : Bool
  valid : Bool
}

pub fn BsdfKind::is_delta(self : BsdfKind) -> Bool {
  match self {
    Mirror(_) | Dielectric(_, _) => true
    _ => false
  }
}

pub fn BsdfKind::continuation_prob(self : BsdfKind) -> Double {
  match self {
    Diffuse(a) => clamp_d(a.max_comp(), 0.25, 0.92)
    Glossy(d, s, _) => clamp_d(d.add(s).max_comp(), 0.35, 0.94)
    Mirror(a) => clamp_d(a.max_comp(), 0.5, 0.96)
    Dielectric(_, tint) => clamp_d(tint.max_comp(), 0.5, 0.97)
    Emissive(_) => 0.0
  }
}

/// Evaluate non-delta BSDF f(wo, wi) along with both forward and reverse solid-angle PDFs
/// (required by Georgiev VCM bidirectional MIS recurrence!).
pub fn eval_bsdf(
  kind : BsdfKind,
  n : Vec3,
  wo : Vec3,
  wi : Vec3,
) -> BsdfEval {
  let cos_o = n.dot(wo)
  let cos_i = n.dot(wi)
  if cos_o <= 1.0e-5 || cos_i <= 1.0e-5 {
    return { f: Vec3::zero(), fwd_pdf_w: 0.0, rev_pdf_w: 0.0 }
  }
  match kind {
    Diffuse(albedo) => {
      let f = albedo.scale(INV_PI)
      { f, fwd_pdf_w: cos_i * INV_PI, rev_pdf_w: cos_o * INV_PI }
    }
    Glossy(diff, spec, exp) => {
      let diff_lum = max_d(diff.luminance(), 1.0e-5)
      let spec_lum = max_d(spec.luminance(), 1.0e-5)
      let p_spec = spec_lum / (diff_lum + spec_lum)
      let p_diff = 1.0 - p_spec

      // Forward reflection of wo
      let refl_o = reflect_vec(wo, n)
      let dot_ro_i = max_d(0.0, refl_o.dot(wi))
      let lobe_norm = (exp.to_double() + 2.0) * (0.5 * INV_PI)
      let lobe_pdf_norm = (exp.to_double() + 1.0) * (0.5 * INV_PI)
      let pow_f = pow_int(dot_ro_i, exp)

      let f_diff = diff.scale(INV_PI)
      let f_spec = spec.scale(lobe_norm * pow_f)
      let f = f_diff.add(f_spec)

      // Reverse reflection of wi for bidirectional reverse PDF
      let refl_i = reflect_vec(wi, n)
      let dot_ri_o = max_d(0.0, refl_i.dot(wo))
      let pow_r = pow_int(dot_ri_o, exp)

      let fwd_pdf = p_diff * (cos_i * INV_PI) + p_spec * (lobe_pdf_norm * pow_f)
      let rev_pdf = p_diff * (cos_o * INV_PI) + p_spec * (lobe_pdf_norm * pow_r)
      { f, fwd_pdf_w: fwd_pdf, rev_pdf_w: rev_pdf }
    }
    _ => { f: Vec3::zero(), fwd_pdf_w: 0.0, rev_pdf_w: 0.0 }
  }
}

/// Importance-sample BSDF direction (handling Diffuse, Glossy, Mirror, and Dielectric Refraction).
pub fn sample_bsdf(
  kind : BsdfKind,
  geom_n : Vec3,
  wo : Vec3,
  rng : Pcg32,
  tir_counter : Ref[Int],
) -> BsdfSample {
  let empty : BsdfSample = {
    wi: Vec3::zero(),
    f: Vec3::zero(),
    cos_theta: 0.0,
    pdf_w: 0.0,
    rev_pdf_w: 0.0,
    is_delta: false,
    valid: false,
  }
  match kind {
    Emissive(_) => empty
    Diffuse(albedo) => {
      let n = if geom_n.dot(wo) >= 0.0 { geom_n } else { geom_n.neg() }
      let (wi, pdf) = sample_cosine_hemisphere(n, rng.next_f64(), rng.next_f64())
      let cos_i = max_d(0.0, n.dot(wi))
      let cos_o = max_d(0.0, n.dot(wo))
      {
        wi,
        f: albedo.scale(INV_PI),
        cos_theta: cos_i,
        pdf_w: pdf,
        rev_pdf_w: max_d(cos_o * INV_PI, 1.0e-6),
        is_delta: false,
        valid: cos_i > 1.0e-5,
      }
    }
    Glossy(diff, spec, exp) => {
      let n = if geom_n.dot(wo) >= 0.0 { geom_n } else { geom_n.neg() }
      let diff_lum = max_d(diff.luminance(), 1.0e-5)
      let spec_lum = max_d(spec.luminance(), 1.0e-5)
      let p_spec = spec_lum / (diff_lum + spec_lum)
      let wi = if rng.next_f64() < p_spec {
        let refl = reflect_vec(wo, n).norm()
        let onb = Onb::from_normal(refl)
        let cos_a = root_n(rng.next_f64(), exp + 1)
        let sin_a = max_d(0.0, 1.0 - cos_a * cos_a).sqrt()
        let phi = TAU * rng.next_f64()
        onb.to_world(Vec3::new(sin_a * cos_d(phi), sin_a * sin_d(phi), cos_a)).norm()
      } else {
        let (d, _) = sample_cosine_hemisphere(n, rng.next_f64(), rng.next_f64())
        d
      }
      let cos_i = n.dot(wi)
      if cos_i <= 1.0e-5 {
        return empty
      }
      let ev = eval_bsdf(kind, n, wo, wi)
      {
        wi,
        f: ev.f,
        cos_theta: cos_i,
        pdf_w: max_d(ev.fwd_pdf_w, 1.0e-6),
        rev_pdf_w: max_d(ev.rev_pdf_w, 1.0e-6),
        is_delta: false,
        valid: true,
      }
    }
    Mirror(albedo) => {
      let n = if geom_n.dot(wo) >= 0.0 { geom_n } else { geom_n.neg() }
      let wi = reflect_vec(wo, n).norm()
      let cos_i = max_d(1.0e-4, abs_d(n.dot(wi)))
      {
        wi,
        f: albedo.scale(1.0 / cos_i),
        cos_theta: cos_i,
        pdf_w: 1.0,
        rev_pdf_w: 1.0,
        is_delta: true,
        valid: true,
      }
    }
    Dielectric(ior, tint) => {
      let cos_raw = geom_n.dot(wo)
      let entering = cos_raw > 0.0
      let n = if entering { geom_n } else { geom_n.neg() }
      let eta = if entering { 1.0 / ior } else { ior }
      let fr = fresnel_dielectric(cos_raw, ior)

      if rng.next_f64() < fr {
        let wi = reflect_vec(wo, n).norm()
        let cos_i = max_d(1.0e-4, abs_d(n.dot(wi)))
        {
          wi,
          f: tint.scale(fr / cos_i),
          cos_theta: cos_i,
          pdf_w: max_d(fr, 1.0e-5),
          rev_pdf_w: max_d(fr, 1.0e-5),
          is_delta: true,
          valid: true,
        }
      } else {
        let wi_res = try {
          refract_vec(wo, n, eta)
        } catch {
          TotalInternalReflection => {
            tir_counter.val = tir_counter.val + 1
            let wi_r = reflect_vec(wo, n).norm()
            let cos_i = max_d(1.0e-4, abs_d(n.dot(wi_r)))
            return {
              wi: wi_r,
              f: tint.scale(1.0 / cos_i),
              cos_theta: cos_i,
              pdf_w: 1.0,
              rev_pdf_w: 1.0,
              is_delta: true,
              valid: true,
            }
          }
          _ => return empty
        }
        let cos_t = max_d(1.0e-4, abs_d(n.dot(wi_res)))
        let trans = max_d(1.0 - fr, 1.0e-5)
        {
          wi: wi_res,
          f: tint.scale(trans / cos_t),
          cos_theta: cos_t,
          pdf_w: trans,
          rev_pdf_w: trans,
          is_delta: true,
          valid: true,
        }
      }
    }
  }
}
