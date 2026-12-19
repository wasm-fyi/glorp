fn compute_lab_stats(lab : Array[Color3]) -> (Color3, Color3) {
  let n = lab.length().to_double()
  let mut m0 = 0.0
  let mut m1 = 0.0
  let mut m2 = 0.0
  for i = 0; i < lab.length(); i = i + 1 {
    m0 = m0 + lab[i].c0
    m1 = m1 + lab[i].c1
    m2 = m2 + lab[i].c2
  }
  m0 = m0 / n
  m1 = m1 / n
  m2 = m2 / n

  let mut v0 = 0.0
  let mut v1 = 0.0
  let mut v2 = 0.0
  for i = 0; i < lab.length(); i = i + 1 {
    let d0 = lab[i].c0 - m0
    let d1 = lab[i].c1 - m1
    let d2 = lab[i].c2 - m2
    v0 = v0 + d0 * d0
    v1 = v1 + d1 * d1
    v2 = v2 + d2 * d2
  }
  (
    { c0: m0, c1: m1, c2: m2 },
    { c0: (v0 / n).sqrt(), c1: (v1 / n).sqrt(), c2: (v2 / n).sqrt() },
  )
}

/// Stage 1: Classic Reinhard et al. (2001) decorrelated l-alpha-beta moment transfer.
fn reinhard_lab_transfer(src_lab : Array[Color3], ref_lab : Array[Color3]) -> Array[Color3] {
  let (mu_s, sig_s) = compute_lab_stats(src_lab)
  let (mu_r, sig_r) = compute_lab_stats(ref_lab)

  let sc0 = sig_r.c0 / m_max(sig_s.c0, 1.0e-6)
  let sc1 = sig_r.c1 / m_max(sig_s.c1, 1.0e-6)
  let sc2 = sig_r.c2 / m_max(sig_s.c2, 1.0e-6)

  let out : Array[Color3] = Array::make(src_lab.length(), { c0: 0.0, c1: 0.0, c2: 0.0 })
  for i = 0; i < src_lab.length(); i = i + 1 {
    let p = src_lab[i]
    out[i] = {
      c0: (p.c0 - mu_s.c0) * sc0 + mu_r.c0,
      c1: (p.c1 - mu_s.c1) * sc1 + mu_r.c1,
      c2: (p.c2 - mu_s.c2) * sc2 + mu_r.c2,
    }
  }
  out
}
