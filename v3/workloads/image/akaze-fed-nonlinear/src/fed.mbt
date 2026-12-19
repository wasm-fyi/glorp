/// Fast Explicit Diffusion (FED) cycle time-step generator (Grewenig, Weickert, Bruhn 2010).
/// Computes Leja-ordered explicit step sizes tau_j such that total process time T = sum(tau_j)
/// remains numerically stable for explicit Perona-Malik diffusion.
fn fed_tau_by_process_time(t_span : Double, tau_max : Double) -> Array[Double] {
  if t_span <= 0.0 {
    return []
  }
  let mut n = 1
  while true {
    let nf = n.to_double()
    let c = 3.0 * tau_max / (t_span * (nf * nf + nf))
    if c >= 1.0 || n >= 24 {
      break
    }
    n = n + 1
  }

  let raw_tau : Array[Double] = Array::make(n, 0.0)
  let mut sum_tau = 0.0
  let denom = (4 * n + 2).to_double()
  for j = 0; j < n; j = j + 1 {
    let angle = PI * (2 * j + 1).to_double() / denom
    let cs = m_cos(angle)
    let tau = tau_max / (2.0 * cs * cs)
    raw_tau[j] = tau
    sum_tau = sum_tau + tau
  }

  let scale = t_span / sum_tau
  // Deterministic Leja-like reordering (interleave large and small steps to suppress intermediate blowup)
  let ordered : Array[Double] = Array::make(n, 0.0)
  let mut lo = 0
  let mut hi = n - 1
  for k = 0; k < n; k = k + 1 {
    if k % 2 == 0 {
      ordered[k] = raw_tau[hi] * scale
      hi = hi - 1
    } else {
      ordered[k] = raw_tau[lo] * scale
      lo = lo + 1
    }
  }
  ordered
}

fn gaussian_blur(src : GrayImage, sigma : Double) -> GrayImage {
  let w = src.w
  let h = src.h
  let radius = m_max(1.0, (2.5 * sigma)).to_int()
  let klen = 2 * radius + 1
  let kern = FixedArray::make(klen, 0.0)
  let mut ksum = 0.0
  let inv2s2 = 1.0 / (2.0 * sigma * sigma)
  for i = -radius; i <= radius; i = i + 1 {
    let v = m_exp(-(i * i).to_double() * inv2s2)
    kern[i + radius] = v
    ksum = ksum + v
  }
  for i = 0; i < klen; i = i + 1 {
    kern[i] = kern[i] / ksum
  }

  let tmp = GrayImage::new(w, h)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let mut acc = 0.0
      for k = -radius; k <= radius; k = k + 1 {
        acc = acc + src.at(x + k, y) * kern[k + radius]
      }
      tmp.data[y * w + x] = acc
    }
  }

  let dst = GrayImage::new(w, h)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let mut acc = 0.0
      for k = -radius; k <= radius; k = k + 1 {
        acc = acc + tmp.at(x, y + k) * kern[k + radius]
      }
      dst.data[y * w + x] = acc
    }
  }
  dst
}

fn scharr_derivatives(src : GrayImage, step : Int) -> (GrayImage, GrayImage) {
  let w = src.w
  let h = src.h
  let lx = GrayImage::new(w, h)
  let ly = GrayImage::new(w, h)
  let inv32 = 1.0 / (32.0 * step.to_double())

  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let p00 = src.at(x - step, y - step)
      let p10 = src.at(x, y - step)
      let p20 = src.at(x + step, y - step)
      let p01 = src.at(x - step, y)
      let p21 = src.at(x + step, y)
      let p02 = src.at(x - step, y + step)
      let p12 = src.at(x, y + step)
      let p22 = src.at(x + step, y + step)

      let gx = (3.0 * (p20 - p00) + 10.0 * (p21 - p01) + 3.0 * (p22 - p02)) * inv32
      let gy = (3.0 * (p02 - p00) + 10.0 * (p12 - p10) + 3.0 * (p22 - p20)) * inv32
      lx.data[y * w + x] = gx
      ly.data[y * w + x] = gy
    }
  }
  (lx, ly)
}

/// Estimate contrast factor k as the 70th percentile of gradient magnitudes (Perona-Malik / AKAZE).
fn compute_contrast_factor(img : GrayImage, perc : Double) -> Double {
  let smoothed = gaussian_blur(img, 1.0)
  let (lx, ly) = scharr_derivatives(smoothed, 1)
  let nbins = 256
  let hist = FixedArray::make(nbins, 0)
  let mut max_g = 1.0e-6
  let mags = FixedArray::make(img.w * img.h, 0.0)

  for i = 0; i < img.w * img.h; i = i + 1 {
    let g = (lx.data[i] * lx.data[i] + ly.data[i] * ly.data[i]).sqrt()
    mags[i] = g
    if g > max_g { max_g = g }
  }

  let mut count = 0
  for i = 0; i < mags.length(); i = i + 1 {
    if mags[i] > 1.0e-7 {
      let b = m_floor_i(mags[i] / max_g * (nbins - 1).to_double())
      let bi = if b < 0 { 0 } else if b >= nbins { nbins - 1 } else { b }
      hist[bi] = hist[bi] + 1
      count = count + 1
    }
  }
  if count == 0 {
    return 0.05
  }

  let target = (count.to_double() * perc).to_int()
  let mut acc = 0
  let mut kbin = nbins - 1
  for b = 0; b < nbins; b = b + 1 {
    acc = acc + hist[b]
    if acc >= target {
      kbin = b
      break
    }
  }
  m_max(0.005, max_g * (kbin.to_double() / (nbins - 1).to_double()))
}

/// Perona-Malik PM2 conductivity: g(|grad L|) = 1 / (1 + |grad L|^2 / k^2)
fn pm_conductivity(lx : GrayImage, ly : GrayImage, k : Double) -> GrayImage {
  let g = GrayImage::new(lx.w, lx.h)
  let inv_k2 = 1.0 / (k * k + 1.0e-12)
  for i = 0; i < lx.w * lx.h; i = i + 1 {
    let g2 = lx.data[i] * lx.data[i] + ly.data[i] * ly.data[i]
    g.data[i] = 1.0 / (1.0 + g2 * inv_k2)
  }
  g
}

/// Single explicit 2D nonlinear diffusion step: L_{t+tau} = L_t + tau * div(flow * grad(L_t))
fn nld_step_scalar(lt : GrayImage, flow : GrayImage, tau : Double) -> GrayImage {
  let w = lt.w
  let h = lt.h
  let out = GrayImage::new(w, h)
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      let c = lt.at(x, y)
      let fc = flow.at(x, y)
      let xp = 0.5 * (fc + flow.at(x + 1, y)) * (lt.at(x + 1, y) - c)
      let xm = 0.5 * (fc + flow.at(x - 1, y)) * (lt.at(x - 1, y) - c)
      let yp = 0.5 * (fc + flow.at(x, y + 1)) * (lt.at(x, y + 1) - c)
      let ym = 0.5 * (fc + flow.at(x, y - 1)) * (lt.at(x, y - 1) - c)
      out.data[y * w + x] = c + tau * (xp + xm + yp + ym)
    }
  }
  out
}

fn downsample_2x(src : GrayImage) -> GrayImage {
  let nw = src.w / 2
  let nh = src.h / 2
  let dst = GrayImage::new(nw, nh)
  for y = 0; y < nh; y = y + 1 {
    for x = 0; x < nw; x = x + 1 {
      let sx = 2 * x
      let sy = 2 * y
      dst.data[y * nw + x] = 0.25 * (src.at(sx, sy) + src.at(sx + 1, sy) + src.at(sx, sy + 1) + src.at(sx + 1, sy + 1))
    }
  }
  dst
}
