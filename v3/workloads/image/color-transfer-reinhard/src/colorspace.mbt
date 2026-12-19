const IMG_W : Int = 64
const IMG_H : Int = 64
const IMG_N : Int = 4096

priv struct Color3 {
  c0 : Double
  c1 : Double
  c2 : Double
}

fn synthesize_target_cool() -> Array[Color3] {
  let out : Array[Color3] = Array::make(IMG_N, { c0: 0.0, c1: 0.0, c2: 0.0 })
  for y = 0; y < IMG_H; y = y + 1 {
    let fy = y.to_double() / IMG_H.to_double()
    for x = 0; x < IMG_W; x = x + 1 {
      let fx = x.to_double() / IMG_W.to_double()
      // Cool twilight sky + mountain silhouettes + moon reflection
      let mut r = 0.08 + 0.16 * (1.0 - fy) + 0.06 * m_sin(fx * 6.0 + fy * 3.0)
      let mut g = 0.18 + 0.25 * (1.0 - fy) + 0.08 * m_cos(fx * 5.0 - fy * 4.0)
      let mut b = 0.35 + 0.45 * (1.0 - fy) + 0.10 * m_sin(fx * 8.0)

      let ridge = 0.55 + 0.09 * m_sin(fx * 9.0) + 0.04 * m_cos(fx * 19.0)
      if fy > ridge {
        r = r * 0.45 + 0.04
        g = g * 0.55 + 0.06
        b = b * 0.65 + 0.09
      }

      let dx = fx - 0.72
      let dy = fy - 0.24
      if dx * dx + dy * dy < 0.008 {
        r = 0.78
        g = 0.86
        b = 0.96
      }

      out[y * IMG_W + x] = {
        c0: m_clamp(r, 0.01, 1.0),
        c1: m_clamp(g, 0.01, 1.0),
        c2: m_clamp(b, 0.01, 1.0),
      }
    }
  }
  out
}

fn synthesize_reference_warm() -> Array[Color3] {
  let out : Array[Color3] = Array::make(IMG_N, { c0: 0.0, c1: 0.0, c2: 0.0 })
  for y = 0; y < IMG_H; y = y + 1 {
    let fy = y.to_double() / IMG_H.to_double()
    for x = 0; x < IMG_W; x = x + 1 {
      let fx = x.to_double() / IMG_W.to_double()
      // Golden sunset + crimson clouds + deep violet horizon
      let mut r = 0.85 - 0.35 * fy + 0.12 * m_sin(fx * 7.0 + fy * 2.0)
      let mut g = 0.48 - 0.28 * fy + 0.14 * m_cos(fx * 5.0 + fy * 4.0)
      let mut b = 0.18 + 0.22 * fy + 0.10 * m_sin(fx * 11.0)

      let dx = fx - 0.35
      let dy = fy - 0.32
      if dx * dx + dy * dy < 0.018 {
        r = 0.98
        g = 0.76
        b = 0.24
      }

      out[y * IMG_W + x] = {
        c0: m_clamp(r, 0.01, 1.0),
        c1: m_clamp(g, 0.01, 1.0),
        c2: m_clamp(b, 0.01, 1.0),
      }
    }
  }
  out
}

/// Convert sRGB [0, 1] -> Reinhard l-alpha-beta decorrelated opponent space
fn rgb_to_lab(rgb : Array[Color3]) -> Array[Color3] {
  let out : Array[Color3] = Array::make(rgb.length(), { c0: 0.0, c1: 0.0, c2: 0.0 })
  let s1 = 1.0 / 3.0.sqrt()
  let s2 = 1.0 / 6.0.sqrt()
  let s3 = 1.0 / 2.0.sqrt()

  for i = 0; i < rgb.length(); i = i + 1 {
    let p = rgb[i]
    let r = m_max(p.c0, 0.004)
    let g = m_max(p.c1, 0.004)
    let b = m_max(p.c2, 0.004)

    // RGB -> LMS (Ruderman et al. 1998)
    let l = 0.3811 * r + 0.5783 * g + 0.0402 * b
    let m = 0.1967 * r + 0.7244 * g + 0.0782 * b
    let s = 0.0241 * r + 0.1288 * g + 0.8444 * b

    let ll = m_log10(m_max(l, 1.0e-5))
    let lm = m_log10(m_max(m, 1.0e-5))
    let ls = m_log10(m_max(s, 1.0e-5))

    let l_star = s1 * (ll + lm + ls)
    let alpha = s2 * (ll + lm - 2.0 * ls)
    let beta = s3 * (ll - lm)
    out[i] = { c0: l_star, c1: alpha, c2: beta }
  }
  out
}

/// Convert Reinhard l-alpha-beta -> sRGB [0, 1]
fn lab_to_rgb(lab : Array[Color3]) -> Array[Color3] {
  let out : Array[Color3] = Array::make(lab.length(), { c0: 0.0, c1: 0.0, c2: 0.0 })
  let s1 = 1.0 / 3.0.sqrt()
  let s2 = 1.0 / 6.0.sqrt()
  let s3 = 1.0 / 2.0.sqrt()

  for i = 0; i < lab.length(); i = i + 1 {
    let p = lab[i]
    let l0 = s1 * p.c0
    let a0 = s2 * p.c1
    let b0 = s3 * p.c2

    let ll = l0 + a0 + b0
    let lm = l0 + a0 - b0
    let ls = l0 - 2.0 * a0

    let l = m_pow10(m_clamp(ll, -4.0, 2.0))
    let m = m_pow10(m_clamp(lm, -4.0, 2.0))
    let s = m_pow10(m_clamp(ls, -4.0, 2.0))

    let r = 4.4679 * l - 3.5873 * m + 0.1193 * s
    let g = -1.2186 * l + 2.3809 * m - 0.1624 * s
    let b = 0.0497 * l - 0.2439 * m + 1.2045 * s

    out[i] = {
      c0: m_clamp(r, 0.0, 1.0),
      c1: m_clamp(g, 0.0, 1.0),
      c2: m_clamp(b, 0.0, 1.0),
    }
  }
  out
}
