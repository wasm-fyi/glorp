// Symmetric tridiagonal test suite generators and eigen-residual / orthogonality verifiers

fn splitmix64(state : UInt64) -> UInt64 {
  let z0 = state + 0x9E3779B97F4A7C15UL
  let z1 = (z0 ^ (z0 >> 30)) * 0xBF58476D1CE4E5B9UL
  let z2 = (z1 ^ (z1 >> 27)) * 0x94D049BB133111EBUL
  z2 ^ (z2 >> 31)
}

fn build_tridiag_system(n : Int, kind : Int, seed : UInt64) -> SymTridiag {
  let diag = Array::make(n, 0.0)
  let offdiag = Array::make(n - 1, 0.0)
  let mut rng = seed

  if kind == 0 {
    // 1D discrete Laplacian + smooth potential
    for i = 0; i < n; i = i + 1 {
      let t = i.to_double() / n.to_double()
      diag[i] = 2.0 + 0.35 * @math.sin(6.283185307179586 * t)
      if i + 1 < n {
        offdiag[i] = -1.0 + 0.05 * @math.cos(4.0 * t)
      }
    }
  } else if kind == 1 {
    // Wilkinson-style symmetric tridiagonal (forces near-degenerate eigenvalue pairs -> heavy deflation)
    let mid = (n - 1).to_double() * 0.5
    for i = 0; i < n; i = i + 1 {
      diag[i] = (i.to_double() - mid).abs() * 0.5
      if i + 1 < n {
        offdiag[i] = 1.0
      }
    }
  } else if kind == 2 {
    // Kac / Clement symmetric tridiagonal (exact integer/symmetric spectrum structure)
    for i = 0; i < n; i = i + 1 {
      diag[i] = 0.0
      if i + 1 < n {
        let a = (i + 1).to_double()
        let b = (n - 1 - i).to_double()
        offdiag[i] = (a * b).sqrt()
      }
    }
  } else {
    // Graded random-perturbed symmetric tridiagonal
    for i = 0; i < n; i = i + 1 {
      rng = splitmix64(rng)
      let u1 = (rng >> 11).to_double() * (1.0 / 9007199254740992.0)
      diag[i] = 1.0 + 0.2 * i.to_double() + 0.6 * (u1 - 0.5)
      if i + 1 < n {
        rng = splitmix64(rng)
        let u2 = (rng >> 11).to_double() * (1.0 / 9007199254740992.0)
        offdiag[i] = 0.75 * (u2 - 0.5) + (if i % 3 == 0 { 0.8 } else { -0.45 })
      }
    }
  }

  { n, diag, offdiag }
}

priv struct EigMetrics {
  rel_residual : Double
  ortho_error : Double
  total_deflated : Int
  total_sec_iters : Int
  tree_digest : UInt64
}

fn accumulate_tree_stats(node : MergeTreeNode) -> (Int, Int, UInt64) {
  let mut defl = node.deflated_count
  let mut iters = node.secular_iters
  let mut dig = (node.size.to_uint64() << 16) ^
    (node.split_idx + 1).to_uint64() ^
    (node.active_count.to_uint64() << 8) ^
    node.secular_roots.length().to_uint64()
  dig = dig ^ (node.rho * 1.0e6).round().to_int64().reinterpret_as_uint64()
  for i = 0; i < node.deflation_mask.length(); i = i + 1 {
    let tag : UInt64 = match node.deflation_mask[i] {
      Active => 1UL
      DeflatedSmallZ => 2UL
      DeflatedMerged => 3UL
    }
    dig = (dig * 1099511628211UL) ^ tag
  }
  match node.left {
    Some(l) => {
      let (ld, li, ldig) = accumulate_tree_stats(l)
      defl = defl + ld
      iters = iters + li
      dig = dig ^ (ldig * 0x9E3779B97F4A7C15UL)
    }
    None => ()
  }
  match node.right {
    Some(r) => {
      let (rd, ri, rdig) = accumulate_tree_stats(r)
      defl = defl + rd
      iters = iters + ri
      dig = dig ^ (rdig * 0xBF58476D1CE4E5B9UL)
    }
    None => ()
  }
  (defl, iters, dig)
}

fn verify_eigensystem(mat : SymTridiag, res : EigResult) -> EigMetrics {
  let n = mat.n

  // 1. Eigen-residual ||T * Q - Q * Lambda||_F / ||T||_F
  let mut t_frob_sq = 0.0
  for i = 0; i < n; i = i + 1 {
    t_frob_sq = t_frob_sq + mat.diag[i] * mat.diag[i]
    if i + 1 < n {
      t_frob_sq = t_frob_sq + 2.0 * mat.offdiag[i] * mat.offdiag[i]
    }
  }
  let mut res_sq = 0.0
  for j = 0; j < n; j = j + 1 {
    let lam = res.evals[j]
    for i = 0; i < n; i = i + 1 {
      let mut tq = mat.diag[i] * res.q[i * n + j]
      if i > 0 {
        tq = tq + mat.offdiag[i - 1] * res.q[(i - 1) * n + j]
      }
      if i + 1 < n {
        tq = tq + mat.offdiag[i] * res.q[(i + 1) * n + j]
      }
      let diff = tq - lam * res.q[i * n + j]
      res_sq = res_sq + diff * diff
    }
  }
  let rel_residual = res_sq.sqrt() / (if t_frob_sq > 1.0e-24 { t_frob_sq.sqrt() } else { 1.0 })

  // 2. Orthogonality error ||Q^T * Q - I||_F
  let mut ortho_sq = 0.0
  for i = 0; i < n; i = i + 1 {
    for j = i; j < n; j = j + 1 {
      let mut dot = 0.0
      for r = 0; r < n; r = r + 1 {
        dot = dot + res.q[r * n + i] * res.q[r * n + j]
      }
      let target = if i == j { 1.0 } else { 0.0 }
      let d = dot - target
      ortho_sq = ortho_sq + (if i == j { d * d } else { 2.0 * d * d })
    }
  }

  let (total_deflated, total_sec_iters, tree_digest) = accumulate_tree_stats(res.tree)
  { rel_residual, ortho_error: ortho_sq.sqrt(), total_deflated, total_sec_iters, tree_digest }
}
