///|
/// Robust IRLS tricube LOESS fitter building a 101-bin GC-content correction LUT.
pub struct GcLoessLut {
  lut : FixedArray[Double]
  n_grid : Int
}

///|
fn tricube(u : Double) -> Double {
  let a = if u < 0.0 { -u } else { u }
  if a >= 1.0 {
    0.0
  } else {
    let t = 1.0 - a * a * a
    t * t * t
  }
}

///|
fn bisquare(r : Double, mad : Double) -> Double {
  if mad <= 1.0e-9 {
    1.0
  } else {
    let u = (if r < 0.0 { -r } else { r }) / (6.0 * mad)
    if u >= 1.0 {
      0.0
    } else {
      let t = 1.0 - u * u
      t * t
    }
  }
}

///|
fn weighted_local_linear(
  gc : FixedArray[Double],
  log2_raw : FixedArray[Double],
  robust_w : FixedArray[Double],
  x0 : Double,
  bandwidth : Double,
) -> Double {
  let n = gc.length()
  let mut sw = 0.0
  let mut swx = 0.0
  let mut swy = 0.0
  let mut swxx = 0.0
  let mut swxy = 0.0
  for i = 0; i < n; i = i + 1 {
    let dx = gc[i] - x0
    let k = tricube(dx / bandwidth) * robust_w[i]
    if k > 0.0 {
      let y = log2_raw[i]
      sw = sw + k
      swx = swx + k * dx
      swy = swy + k * y
      swxx = swxx + k * dx * dx
      swxy = swxy + k * dx * y
    }
  }
  if sw <= 1.0e-9 {
    return 0.0
  }
  let denom = sw * swxx - swx * swx
  if (if denom < 0.0 { -denom } else { denom }) <= 1.0e-12 {
    swy / sw
  } else {
    // At dx = x - x0 = 0, local linear prediction is the intercept beta0
    (swxx * swy - swx * swxy) / denom
  }
}

///|
fn sort_doubles(arr : FixedArray[Double], n : Int) -> Unit {
  for i = 1; i < n; i = i + 1 {
    let key = arr[i]
    let mut j = i - 1
    while j >= 0 && arr[j] > key {
      arr[j + 1] = arr[j]
      j = j - 1
    }
    arr[j + 1] = key
  }
}

///|
pub fn GcLoessLut::fit(
  gc : FixedArray[Double],
  log2_raw : FixedArray[Double],
) -> GcLoessLut {
  let n = gc.length()
  let n_grid = 101
  let lut = FixedArray::make(n_grid, 0.0)
  let robust_w = FixedArray::make(n, 1.0)
  let abs_res = FixedArray::make(n, 0.0)
  let bandwidth = 0.14

  // 2 IRLS passes: first fit all bins, then downweight CNV outlier residuals
  for iter = 0; iter < 2; iter = iter + 1 {
    for g = 0; g < n_grid; g = g + 1 {
      let x0 = g.to_double() / 100.0
      lut[g] = weighted_local_linear(gc, log2_raw, robust_w, x0, bandwidth)
    }
    if iter == 0 {
      for i = 0; i < n; i = i + 1 {
        let pred = eval_lut(lut, n_grid, gc[i])
        let r = log2_raw[i] - pred
        abs_res[i] = if r < 0.0 { -r } else { r }
      }
      sort_doubles(abs_res, n)
      let mad = abs_res[n / 2]
      for i = 0; i < n; i = i + 1 {
        let pred = eval_lut(lut, n_grid, gc[i])
        robust_w[i] = bisquare(log2_raw[i] - pred, mad)
      }
    }
  }
  { lut, n_grid }
}

///|
fn eval_lut(lut : FixedArray[Double], n_grid : Int, gc_val : Double) -> Double {
  let clamped = if gc_val < 0.0 {
    0.0
  } else if gc_val > 1.0 {
    1.0
  } else {
    gc_val
  }
  let pos = clamped * (n_grid - 1).to_double()
  let idx = pos.to_int()
  if idx >= n_grid - 1 {
    lut[n_grid - 1]
  } else {
    let frac = pos - idx.to_double()
    lut[idx] * (1.0 - frac) + lut[idx + 1] * frac
  }
}

///|
pub fn GcLoessLut::correct_bin(
  self : GcLoessLut,
  gc_val : Double,
  raw_log2 : Double,
) -> (Double, Double) {
  let bias = eval_lut(self.lut, self.n_grid, gc_val)
  (raw_log2 - bias, bias)
}

///|
pub fn median_center(vals : FixedArray[Double]) -> Double {
  let n = vals.length()
  let copy = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    copy[i] = vals[i]
  }
  sort_doubles(copy, n)
  let med = copy[n / 2]
  for i = 0; i < n; i = i + 1 {
    vals[i] = vals[i] - med
  }
  med
}
