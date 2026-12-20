///|
pub struct FftPlan {
  n : Int
  bitrev : FixedArray[Int]
  tw_cos : FixedArray[Double]
  tw_sin : FixedArray[Double]
}

///|
pub fn FftPlan::new(n : Int) -> FftPlan {
  let mut log2n = 0
  let mut t = n
  while t > 1 {
    log2n = log2n + 1
    t = t >> 1
  }
  let bitrev = FixedArray::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let mut x = i
    let mut r = 0
    for b = 0; b < log2n; b = b + 1 {
      r = (r << 1) | (x & 1)
      x = x >> 1
    }
    bitrev[i] = r
  }
  let half = n >> 1
  let tw_cos = FixedArray::make(half, 0.0)
  let tw_sin = FixedArray::make(half, 0.0)
  let pi2 = 2.0 * @math.PI
  for k = 0; k < half; k = k + 1 {
    let ang = -(pi2 * k.to_double()) / n.to_double()
    tw_cos[k] = @math.cos(ang)
    tw_sin[k] = @math.sin(ang)
  }
  { n, bitrev, tw_cos, tw_sin }
}

///|
pub fn fft_inplace(
  plan : FftPlan,
  re : FixedArray[Double],
  im : FixedArray[Double],
) -> Unit {
  let n = plan.n
  for i = 0; i < n; i = i + 1 {
    let j = plan.bitrev[i]
    if i < j {
      let tr = re[i]
      let ti = im[i]
      re[i] = re[j]
      im[i] = im[j]
      re[j] = tr
      im[j] = ti
    }
  }
  let mut half_step = 1
  let mut tw_stride = n >> 1
  while half_step < n {
    let step = half_step << 1
    let mut group = 0
    while group < n {
      let mut tw_idx = 0
      for k = 0; k < half_step; k = k + 1 {
        let i0 = group + k
        let i1 = i0 + half_step
        let wr = plan.tw_cos[tw_idx]
        let wi = plan.tw_sin[tw_idx]
        let xr = re[i1]
        let xi = im[i1]
        let tr = xr * wr - xi * wi
        let ti = xr * wi + xi * wr
        let ur = re[i0]
        let ui = im[i0]
        re[i0] = ur + tr
        im[i0] = ui + ti
        re[i1] = ur - tr
        im[i1] = ui - ti
        tw_idx = tw_idx + tw_stride
      }
      group = group + step
    }
    half_step = step
    tw_stride = tw_stride >> 1
  }
}
