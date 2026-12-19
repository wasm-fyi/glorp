pub fn abs_d(x : Double) -> Double {
  if x < 0.0 {
    -x
  } else {
    x
  }
}

pub fn max_d(a : Double, b : Double) -> Double {
  if a > b {
    a
  } else {
    b
  }
}

pub fn min_d(a : Double, b : Double) -> Double {
  if a < b {
    a
  } else {
    b
  }
}

pub fn ln_pure(x_in : Double) -> Double {
  if x_in <= 1.0e-300 {
    return -690.7755278982137
  }
  let mut x = x_in
  let mut exp2 = 0
  while x >= 2.0 {
    x = x * 0.5
    exp2 = exp2 + 1
  }
  while x < 1.0 {
    x = x * 2.0
    exp2 = exp2 - 1
  }
  let y = (x - 1.0) / (x + 1.0)
  let y2 = y * y
  let lnx = 2.0 *
    y *
    (1.0 + y2 * (1.0 / 3.0 + y2 * (1.0 / 5.0 + y2 * (1.0 / 7.0 + y2 / 9.0))))
  let ln2 = 0.6931471805599453
  lnx + exp2.to_double() * ln2
}

pub fn cos_pure(x_in : Double) -> Double {
  let pi = 3.141592653589793
  let two_pi = 6.283185307179586
  let mut x = x_in
  let turns = (x / two_pi).to_int64()
  x = x - turns.to_double() * two_pi
  if x > pi {
    x = x - two_pi
  }
  if x < -pi {
    x = x + two_pi
  }
  let mut sign = 1.0
  if x > 0.5 * pi {
    x = pi - x
    sign = -1.0
  } else if x < -0.5 * pi {
    x = -pi - x
    sign = -1.0
  }
  let x2 = x * x
  sign *
  (1.0 + x2 * (-0.5 + x2 * (1.0 / 24.0 + x2 * (-1.0 / 720.0 + x2 / 40320.0))))
}

pub struct Rng {
  mut state : UInt64
}

pub fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

pub fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9e3779b97f4a7c15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

pub fn Rng::next_normal(self : Rng) -> Double {
  let u1_raw = (self.next_u64() >> 11).to_double() / 9007199254740992.0
  let u2_raw = (self.next_u64() >> 11).to_double() / 9007199254740992.0
  let u1 = max_d(u1_raw, 1.0e-12)
  let r = (-2.0 * ln_pure(u1)).sqrt()
  r * cos_pure(6.283185307179586 * u2_raw)
}

/// Generate T x N return matrix (flattened row-major T*N) with 4 correlated sector blocks
/// plus market beta and regime volatility scaling.
pub fn generate_factor_returns(
  n_assets : Int,
  t_days : Int,
  mkt_beta : Double,
  sector_corr : Double,
  crisis_mult : Double,
  seed : UInt64,
) -> FixedArray[Double] {
  let ret = FixedArray::make(t_days * n_assets, 0.0)
  let rng = Rng::new(seed)

  // Heterogeneous asset volatilities & sector memberships
  let asset_vol = FixedArray::make(n_assets, 0.01)
  let asset_sec = FixedArray::make(n_assets, 0)
  for i = 0; i < n_assets; i = i + 1 {
    let sec = (i * 4) / n_assets
    asset_sec[i] = sec
    // Vol ranges from 0.6% (rates/defensives) to 2.4% (tech/commodities)
    asset_vol[i] = 0.006 + 0.0045 * sec.to_double() + 0.0008 * (i % 5).to_double()
  }

  for t = 0; t < t_days; t = t + 1 {
    let regime_vol = if t >= t_days / 2 && t < (t_days * 3) / 4 {
      crisis_mult
    } else {
      1.0
    }
    let f_mkt = rng.next_normal()
    let f_sec0 = rng.next_normal()
    let f_sec1 = rng.next_normal()
    let f_sec2 = rng.next_normal()
    let f_sec3 = rng.next_normal()

    let idio_w = max_d(1.0 - mkt_beta * mkt_beta - sector_corr * sector_corr, 0.05).sqrt()

    for i = 0; i < n_assets; i = i + 1 {
      let s = asset_sec[i]
      let f_s = if s == 0 {
        f_sec0
      } else if s == 1 {
        f_sec1
      } else if s == 2 {
        f_sec2
      } else {
        f_sec3
      }
      let eps = rng.next_normal()
      let z = mkt_beta * f_mkt + sector_corr * f_s + idio_w * eps
      // Slight positive drift scaled by risk
      let drift = 0.00025 + 0.00005 * (3 - s).to_double()
      ret[t * n_assets + i] = drift + asset_vol[i] * regime_vol * z
    }
  }
  ret
}

/// Compute sample covariance and constant-correlation Ledoit-Wolf shrinkage covariance
pub fn estimate_ledoit_wolf_cov(
  ret : FixedArray[Double],
  start_t : Int,
  len_t : Int,
  n : Int,
  shrinkage_override : Double,
) -> (FixedArray[Double], FixedArray[Double]) {
  let mean = FixedArray::make(n, 0.0)
  for t = start_t; t < start_t + len_t; t = t + 1 {
    let row = t * n
    for i = 0; i < n; i = i + 1 {
      mean[i] = mean[i] + ret[row + i]
    }
  }
  let inv_t = 1.0 / len_t.to_double()
  for i = 0; i < n; i = i + 1 {
    mean[i] = mean[i] * inv_t
  }

  let cov = FixedArray::make(n * n, 0.0)
  for t = start_t; t < start_t + len_t; t = t + 1 {
    let row = t * n
    for i = 0; i < n; i = i + 1 {
      let di = ret[row + i] - mean[i]
      for j = i; j < n; j = j + 1 {
        let dj = ret[row + j] - mean[j]
        cov[i * n + j] = cov[i * n + j] + di * dj
      }
    }
  }

  let inv_tm1 = 1.0 / max_d((len_t - 1).to_double(), 1.0)
  for i = 0; i < n; i = i + 1 {
    for j = i; j < n; j = j + 1 {
      let v = cov[i * n + j] * inv_tm1
      cov[i * n + j] = v
      cov[j * n + i] = v
    }
  }

  // Correlation matrix & average pairwise off-diagonal correlation
  let std = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    std[i] = max_d(cov[i * n + i], 1.0e-12).sqrt()
  }

  let corr = FixedArray::make(n * n, 0.0)
  let mut rho_sum = 0.0
  let mut pairs = 0
  for i = 0; i < n; i = i + 1 {
    corr[i * n + i] = 1.0
    for j = i + 1; j < n; j = j + 1 {
      let mut r = cov[i * n + j] / (std[i] * std[j])
      if r > 0.999999 {
        r = 0.999999
      }
      if r < -0.999999 {
        r = -0.999999
      }
      corr[i * n + j] = r
      corr[j * n + i] = r
      rho_sum = rho_sum + r
      pairs = pairs + 1
    }
  }

  let r_bar = if pairs > 0 { rho_sum / pairs.to_double() } else { 0.0 }

  // Constant-correlation shrinkage target F_ij = r_bar * std_i * std_j (diag = var_i)
  let shrunk = FixedArray::make(n * n, 0.0)
  let delta = shrinkage_override
  for i = 0; i < n; i = i + 1 {
    for j = 0; j < n; j = j + 1 {
      let f_ij = if i == j {
        cov[i * n + i]
      } else {
        r_bar * std[i] * std[j]
      }
      shrunk[i * n + j] = (1.0 - delta) * cov[i * n + j] + delta * f_ij
    }
  }

  // Recompute correlation of shrunk covariance for clustering
  let s_corr = FixedArray::make(n * n, 0.0)
  for i = 0; i < n; i = i + 1 {
    s_corr[i * n + i] = 1.0
    let si = max_d(shrunk[i * n + i], 1.0e-12).sqrt()
    for j = i + 1; j < n; j = j + 1 {
      let sj = max_d(shrunk[j * n + j], 1.0e-12).sqrt()
      let mut r = shrunk[i * n + j] / (si * sj)
      if r > 0.999999 {
        r = 0.999999
      }
      if r < -0.999999 {
        r = -0.999999
      }
      s_corr[i * n + j] = r
      s_corr[j * n + i] = r
    }
  }
  (shrunk, s_corr)
}

/// Solve symmetric positive-definite linear system A * x = b via Gauss-Jordan with partial pivoting
pub fn solve_linear(
  a_in : FixedArray[Double],
  b_in : FixedArray[Double],
  n : Int,
) -> (Bool, FixedArray[Double]) {
  let a = FixedArray::make(n * n, 0.0)
  let b = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    b[i] = b_in[i]
    for j = 0; j < n; j = j + 1 {
      a[i * n + j] = a_in[i * n + j]
    }
  }

  for col = 0; col < n; col = col + 1 {
    let mut piv = col
    let mut max_v = abs_d(a[col * n + col])
    for r = col + 1; r < n; r = r + 1 {
      let v = abs_d(a[r * n + col])
      if v > max_v {
        max_v = v
        piv = r
      }
    }
    if max_v < 1.0e-16 {
      return (false, b)
    }
    if piv != col {
      for c = col; c < n; c = c + 1 {
        let tmp = a[col * n + c]
        a[col * n + c] = a[piv * n + c]
        a[piv * n + c] = tmp
      }
      let tb = b[col]
      b[col] = b[piv]
      b[piv] = tb
    }
    let inv_d = 1.0 / a[col * n + col]
    for r = 0; r < n; r = r + 1 {
      if r != col {
        let factor = a[r * n + col] * inv_d
        for c = col; c < n; c = c + 1 {
          a[r * n + c] = a[r * n + c] - factor * a[col * n + c]
        }
        b[r] = b[r] - factor * b[col]
      }
    }
  }

  let x = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    x[i] = b[i] / a[i * n + i]
  }
  (true, x)
}

pub fn portfolio_variance(cov : FixedArray[Double], w : FixedArray[Double], n : Int) -> Double {
  let mut v = 0.0
  for i = 0; i < n; i = i + 1 {
    let mut row_dot = 0.0
    for j = 0; j < n; j = j + 1 {
      row_dot = row_dot + cov[i * n + j] * w[j]
    }
    v = v + w[i] * row_dot
  }
  v
}
