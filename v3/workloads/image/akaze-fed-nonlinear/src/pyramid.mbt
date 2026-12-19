priv struct ScaleLevel {
  octave : Int
  sublevel : Int
  sigma : Double
  sigma_size : Int
  lt : GrayImage
  lx : GrayImage
  ly : GrayImage
  hessian : GrayImage
}

priv struct NonlinearPyramid {
  levels : Array[ScaleLevel]
  fed_steps_total : Int
  contrast_k : Double
}

fn compute_hessian_response(lt : GrayImage, octave : Int, sublevel : Int, sigma : Double) -> ScaleLevel {
  let sigma_size = m_max(1.0, (sigma / (1 << octave).to_double())).to_int()
  let (lx, ly) = scharr_derivatives(lt, sigma_size)
  let (lxx, lxy) = scharr_derivatives(lx, sigma_size)
  let (_lyx, lyy) = scharr_derivatives(ly, sigma_size)

  let w = lt.w
  let h = lt.h
  let hess = GrayImage::new(w, h)
  let norm = sigma_size.to_double() * sigma_size.to_double()
  let norm2 = norm * norm
  for i = 0; i < w * h; i = i + 1 {
    hess.data[i] = (lxx.data[i] * lyy.data[i] - lxy.data[i] * lxy.data[i]) * norm2
  }
  { octave, sublevel, sigma, sigma_size, lt, lx, ly, hessian: hess }
}

fn build_nonlinear_pyramid(src : GrayImage, octaves : Int, sublevels : Int) -> NonlinearPyramid {
  let k = compute_contrast_factor(src, 0.70)
  let base_sigma = 1.6
  let levels : Array[ScaleLevel] = []
  let mut cur = gaussian_blur(src, base_sigma)
  let mut prev_t = 0.5 * base_sigma * base_sigma
  let mut fed_total = 0

  for o = 0; o < octaves; o = o + 1 {
    if o > 0 {
      cur = downsample_2x(cur)
    }
    let oct_scale = (1 << o).to_double()
    for s = 0; s < sublevels; s = s + 1 {
      // Exponential sigma schedule sigma = base_sigma * 2^(o + s/sublevels)
      let frac = s.to_double() / sublevels.to_double()
      // 2^frac via m_exp(frac * ln2)
      let sigma = base_sigma * oct_scale * m_exp(frac * 0.6931471805599453)
      let evo_t = 0.5 * sigma * sigma
      let dt = evo_t - prev_t
      if dt > 0.0 && !(o == 0 && s == 0) {
        let taus = fed_tau_by_process_time(dt / (oct_scale * oct_scale), 0.25)
        for j = 0; j < taus.length(); j = j + 1 {
          let (gx, gy) = scharr_derivatives(cur, 1)
          let flow = pm_conductivity(gx, gy, k)
          cur = nld_step_scalar(cur, flow, taus[j])
          fed_total = fed_total + 1
        }
      }
      prev_t = evo_t
      levels.push(compute_hessian_response(cur, o, s, sigma))
    }
  }
  { levels, fed_steps_total: fed_total, contrast_k: k }
}
