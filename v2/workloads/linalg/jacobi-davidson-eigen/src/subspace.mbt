pub struct RitzSolution {
  evals : FixedArray[Double]
  evecs : FixedArray[Double] // m x m column-major: eigenvector k at [k * m + i]
  order : FixedArray[Int]    // indices sorted by closeness to target tau
}

/// Classical cyclic Jacobi symmetric eigensolver on m x m matrix `mat` (destroyed in place).
/// Returns eigenvalues `evals[0..m)` and column-major eigenvectors `vecs[col * m + row]`.
pub fn jacobi_sym_eigen(
  mat : FixedArray[Double],
  m : Int,
  evals : FixedArray[Double],
  vecs : FixedArray[Double]
) -> Unit {
  for i = 0; i < m; i = i + 1 {
    for j = 0; j < m; j = j + 1 {
      vecs[i * m + j] = if i == j { 1.0 } else { 0.0 }
    }
  }

  for _sweep = 0; _sweep < 36; _sweep = _sweep + 1 {
    let mut off_max = 0.0
    for p = 0; p < m; p = p + 1 {
      for q = p + 1; q < m; q = q + 1 {
        let apq = abs_f64(mat[p * m + q])
        if apq > off_max {
          off_max = apq
        }
      }
    }
    if off_max <= 1.0e-14 {
      break
    }

    for p = 0; p < m; p = p + 1 {
      for q = p + 1; q < m; q = q + 1 {
        let apq = mat[p * m + q]
        if abs_f64(apq) <= 1.0e-15 {
          continue
        }
        let app = mat[p * m + p]
        let aqq = mat[q * m + q]
        let tau = (aqq - app) / (2.0 * apq)
        let t = if tau >= 0.0 {
          1.0 / (tau + (1.0 + tau * tau).sqrt())
        } else {
          -1.0 / (-tau + (1.0 + tau * tau).sqrt())
        }
        let c = 1.0 / (1.0 + t * t).sqrt()
        let s = t * c

        mat[p * m + p] = app - t * apq
        mat[q * m + q] = aqq + t * apq
        mat[p * m + q] = 0.0
        mat[q * m + p] = 0.0

        for r = 0; r < m; r = r + 1 {
          if r != p && r != q {
            let arp = mat[r * m + p]
            let arq = mat[r * m + q]
            let nrp = c * arp - s * arq
            let nrq = s * arp + c * arq
            mat[r * m + p] = nrp
            mat[p * m + r] = nrp
            mat[r * m + q] = nrq
            mat[q * m + r] = nrq
          }
        }

        let vp_base = p * m
        let vq_base = q * m
        for r = 0; r < m; r = r + 1 {
          let vp = vecs[vp_base + r]
          let vq = vecs[vq_base + r]
          vecs[vp_base + r] = c * vp - s * vq
          vecs[vq_base + r] = s * vp + c * vq
        }
      }
    }
  }

  for i = 0; i < m; i = i + 1 {
    evals[i] = mat[i * m + i]
  }
}

/// Extracts Harmonic Rayleigh-Ritz pairs near target `tau` from orthonormal basis `V[0..m)`
/// and `AV[0..m)` using QR factorization of `W = (A - tau I) V = Q_w * R_w` (without squaring
/// condition numbers!), solving `R_w^{-T} (V^T W) R_w^{-1} z = mu z`.
pub fn extract_harmonic_ritz(
  v : FixedArray[FixedArray[Double]],
  av : FixedArray[FixedArray[Double]],
  m : Int,
  n : Int,
  tau : Double
) -> RitzSolution {
  let hm = FixedArray::make(m * m, 0.0)
  let mv = FixedArray::make(m * m, 0.0)
  for i = 0; i < m; i = i + 1 {
    for j = i; j < m; j = j + 1 {
      let hij = dot_vec(v[i], av[j], n)
      hm[i * m + j] = hij
      hm[j * m + i] = hij
      let mvij = if i == j { hij - tau } else { hij }
      mv[i * m + j] = mvij
      mv[j * m + i] = mvij
    }
  }

  // Form W[j] = AV[j] - tau * V[j] and compute MGS QR: W = Q_w * R_w
  let qw = FixedArray::makei(m, fn(_i) { FixedArray::make(n, 0.0) })
  let rw = FixedArray::make(m * m, 0.0) // row-major m x m upper triangular
  let mut qr_ok = true

  for j = 0; j < m; j = j + 1 {
    for r = 0; r < n; r = r + 1 {
      qw[j][r] = av[j][r] - tau * v[j][r]
    }
    for _pass = 0; _pass < 2; _pass = _pass + 1 {
      for i = 0; i < j; i = i + 1 {
        let c = dot_vec(qw[j], qw[i], n)
        rw[i * m + j] = rw[i * m + j] + c
        axpy_vec(-c, qw[i], qw[j], n)
      }
    }
    let diag = norm2_vec(qw[j], n)
    if diag <= 1.0e-11 {
      qr_ok = false
      break
    }
    rw[j * m + j] = diag
    scale_copy_vec(1.0 / diag, qw[j], qw[j], n)
  }

  let evals = FixedArray::make(m, 0.0)
  let evecs = FixedArray::make(m * m, 0.0)

  if qr_ok {
    // Refined target extraction: minimize ||(A - tau I) V s||_2^2 = s^T (R_w^T R_w) s
    // over unit vectors s in R^m. Unlike Harmonic Ritz mu = s^T M_V s / s^T G s,
    // minimizing ||(A - tau I) V s|| never suffers from spurious zero-denominator roots!
    let gmat = FixedArray::make(m * m, 0.0)
    for i = 0; i < m; i = i + 1 {
      for j = i; j < m; j = j + 1 {
        let mut s = 0.0
        let limit = if i < j { i } else { j }
        for k = 0; k <= limit; k = k + 1 {
          s = s + rw[k * m + i] * rw[k * m + j]
        }
        gmat[i * m + j] = s
        gmat[j * m + i] = s
      }
    }

    let g_vals = FixedArray::make(m, 0.0)
    jacobi_sym_eigen(gmat, m, g_vals, evecs)

    for k = 0; k < m; k = k + 1 {
      let col_base = k * m
      let mut rq = 0.0
      for i = 0; i < m; i = i + 1 {
        let mut row_s = 0.0
        for j = 0; j < m; j = j + 1 {
          row_s = row_s + hm[i * m + j] * evecs[col_base + j]
        }
        rq = rq + evecs[col_base + i] * row_s
      }
      evals[k] = rq
    }

    let order = FixedArray::make(m, 0)
    for i = 0; i < m; i = i + 1 {
      order[i] = i
    }
    for i = 1; i < m; i = i + 1 {
      let key = order[i]
      let key_val = g_vals[key]
      let mut j = i - 1
      while j >= 0 && g_vals[order[j]] > key_val {
        order[j + 1] = order[j]
        j = j - 1
      }
      order[j + 1] = key
    }
    return { evals, evecs, order }
  }

  // Standard Rayleigh-Ritz fallback when W has a near-exact eigenvector (diagonal eigenvalue == tau)
  let hm_copy = FixedArray::make(m * m, 0.0)
  for i = 0; i < m * m; i = i + 1 {
    hm_copy[i] = hm[i]
  }
  jacobi_sym_eigen(hm_copy, m, evals, evecs)

  let order = FixedArray::make(m, 0)
  for i = 0; i < m; i = i + 1 {
    order[i] = i
  }
  for i = 1; i < m; i = i + 1 {
    let key = order[i]
    let key_dist = abs_f64(evals[key] - tau)
    let mut j = i - 1
    while j >= 0 && abs_f64(evals[order[j]] - tau) > key_dist {
      order[j + 1] = order[j]
      j = j - 1
    }
    order[j + 1] = key
  }

  { evals, evecs, order }
}
