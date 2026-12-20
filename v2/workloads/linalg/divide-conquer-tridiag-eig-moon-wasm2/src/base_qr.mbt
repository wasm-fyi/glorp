// Base-case symmetric tridiagonal QR/QL solver with Wilkinson shift for small blocks

fn solve_base_tridiag_ql(
  diag_in : Array[Double],
  off_in : Array[Double],
  start : Int,
  len : Int
) -> EigResult {
  let d = Array::make(len, 0.0)
  let e = Array::make(len, 0.0)
  for i = 0; i < len; i = i + 1 {
    d[i] = diag_in[start + i]
    if i + 1 < len {
      e[i] = off_in[start + i]
    }
  }

  let q = Array::make(len * len, 0.0)
  for i = 0; i < len; i = i + 1 {
    q[i * len + i] = 1.0
  }

  // Standard implicit QL with Wilkinson shift (tqli)
  for l = 0; l < len; l = l + 1 {
    let mut iter = 0
    while true {
      // Look for small sub-diagonal element
      let mut m = l
      while m < len - 1 {
        let dd = d[m].abs() + d[m + 1].abs()
        if e[m].abs() <= 1.0e-15 * (if dd > 1.0 { dd } else { 1.0 }) {
          break
        }
        m = m + 1
      }
      if m == l || iter >= 60 {
        break
      }
      iter = iter + 1

      // Wilkinson shift
      let mut g = (d[l + 1] - d[l]) / (2.0 * e[l])
      let mut r = hypot2(g, 1.0)
      g = d[m] - d[l] + e[l] / (g + sign_as(r, g))

      let mut s = 1.0
      let mut c = 1.0
      let mut p = 0.0
      let mut early_break = false

      for i = m - 1; i >= l; i = i - 1 {
        let f = s * e[i]
        let b = c * e[i]
        r = hypot2(f, g)
        e[i + 1] = r
        if r == 0.0 {
          d[i + 1] = d[i + 1] - p
          e[m] = 0.0
          early_break = true
          break
        }
        s = f / r
        c = g / r
        g = d[i + 1] - p
        r = (d[i] - g) * s + 2.0 * c * b
        p = s * r
        d[i + 1] = g + p
        g = c * r - b

        // Accumulate eigenvectors
        for k = 0; k < len; k = k + 1 {
          let f_q = q[k * len + i + 1]
          let q_ki = q[k * len + i]
          q[k * len + i + 1] = s * q_ki + c * f_q
          q[k * len + i] = c * q_ki - s * f_q
        }
      }
      if !early_break {
        d[l] = d[l] - p
        e[l] = g
        e[m] = 0.0
      }
    }
  }

  // Sort eigenvalues ascending along with columns of Q
  for i = 0; i < len; i = i + 1 {
    let mut best = i
    for j = i + 1; j < len; j = j + 1 {
      if d[j] < d[best] {
        best = j
      }
    }
    if best != i {
      let tmp = d[i]
      d[i] = d[best]
      d[best] = tmp
      for r = 0; r < len; r = r + 1 {
        let tq = q[r * len + i]
        q[r * len + i] = q[r * len + best]
        q[r * len + best] = tq
      }
    }
  }

  let mask : Array[DeflationState] = Array::make(len, DeflationState::Active)
  let tree : MergeTreeNode = {
    size: len,
    split_idx: -1,
    rho: 0.0,
    active_count: len,
    deflated_count: 0,
    secular_iters: 0,
    deflation_mask: mask,
    secular_roots: d.copy(),
    left: None,
    right: None,
  }
  { evals: d, q, tree }
}
