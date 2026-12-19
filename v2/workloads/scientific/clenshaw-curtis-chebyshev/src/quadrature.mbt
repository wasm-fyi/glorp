// In-place radix-2 Cooley-Tukey FFT (forward if invert == false, inverse unscaled if invert == true)
fn fft_radix2(re : FixedArray[Double], im : FixedArray[Double], n : Int, invert : Bool) -> Unit {
  let mut j = 0
  for i = 1; i < n; i = i + 1 {
    let mut bit = n >> 1
    while (j & bit) != 0 {
      j = j ^ bit
      bit = bit >> 1
    }
    j = j ^ bit
    if i < j {
      let tr = re[i]
      let ti = im[i]
      re[i] = re[j]
      im[i] = im[j]
      re[j] = tr
      im[j] = ti
    }
  }

  let sign = if invert { 1.0 } else { -1.0 }
  let mut len = 2
  while len <= n {
    let half = len >> 1
    let ang = sign * TWO_PI / len.to_double()
    let (wlen_s, wlen_c) = sin_cos(ang)
    let mut i = 0
    while i < n {
      let mut wr = 1.0
      let mut wi = 0.0
      for k = 0; k < half; k = k + 1 {
        let u_r = re[i + k]
        let u_i = im[i + k]
        let v_r = re[i + k + half] * wr - im[i + k + half] * wi
        let v_i = re[i + k + half] * wi + im[i + k + half] * wr
        re[i + k] = u_r + v_r
        im[i + k] = u_i + v_i
        re[i + k + half] = u_r - v_r
        im[i + k + half] = u_i - v_i
        let next_wr = wr * wlen_c - wi * wlen_s
        wi = wr * wlen_s + wi * wlen_c
        wr = next_wr
      }
      i = i + len
    }
    len = len << 1
  }

  if invert {
    let inv_n = 1.0 / n.to_double()
    for i = 0; i < n; i = i + 1 {
      re[i] = re[i] * inv_n
      im[i] = im[i] * inv_n
    }
  }
}

// Compute Clenshaw-Curtis quadrature nodes x_j = cos(pi * j / n) and weights w_j in O(N log N)
// via Waldvogel's DCT-I FFT construction.
fn clenshaw_curtis_weights(n : Int) -> (FixedArray[Double], FixedArray[Double]) {
  let m = 2 * n
  let re = FixedArray::make(m, 0.0)
  let im = FixedArray::make(m, 0.0)

  // Length-2n even DFT: sum_{k=0}^n '' v_k cos(pi*j*k/n),
  // where v_k = 2/(1-k^2) for even k, 0 for odd k.
  // Each interior mode 0 < k < n splits half into re[k] and half into re[2n-k].
  for k = 0; k <= n; k = k + 2 {
    let kd = k.to_double()
    let val = 2.0 / (1.0 - kd * kd)
    if k == 0 || k == n {
      re[k] = 0.5 * val
    } else {
      re[k] = 0.5 * val
      re[m - k] = 0.5 * val
    }
  }
  fft_radix2(re, im, m, false)

  let nodes = FixedArray::make(n + 1, 0.0)
  let weights = FixedArray::make(n + 1, 0.0)
  let inv_n = 1.0 / n.to_double()
  for j = 0; j <= n; j = j + 1 {
    nodes[j] = fast_cos(PI * j.to_double() * inv_n)
    let w = 2.0 * re[j] * inv_n
    weights[j] = if j == 0 || j == n { 0.5 * w } else { w }
  }
  (nodes, weights)
}

// Compute Chebyshev expansion coefficients a_k of f sampled at x_j = cos(pi * j / n)
// using length-2n FFT (O(N log N) DCT-I), and return spectral integral sum_{k even} 2/(1-k^2) a_k.
fn dct_chebyshev_integral(samples : FixedArray[Double], n : Int) -> (Double, FixedArray[Double]) {
  let m = 2 * n
  let re = FixedArray::make(m, 0.0)
  let im = FixedArray::make(m, 0.0)
  for j = 0; j <= n; j = j + 1 {
    re[j] = samples[j]
  }
  for j = 1; j < n; j = j + 1 {
    re[m - j] = samples[j]
  }
  fft_radix2(re, im, m, false)

  let coeffs = FixedArray::make(n + 1, 0.0)
  let inv_n = 1.0 / n.to_double()
  for k = 0; k <= n; k = k + 1 {
    let ck = re[k] * inv_n
    coeffs[k] = if k == 0 || k == n { 0.5 * ck } else { ck }
  }
  let mut spec_sum = 2.0 * coeffs[0]
  for k = 2; k <= n; k = k + 2 {
    let kd = k.to_double()
    spec_sum = spec_sum + coeffs[k] * (2.0 / (1.0 - kd * kd))
  }
  (spec_sum, coeffs)
}
