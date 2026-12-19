pub struct TensorMaps {
  harris : FixedArray[Double]
  shi_tomasi : FixedArray[Double]
  traces : FixedArray[Double]
  dets : FixedArray[Double]
}

fn clamp_i(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo {
    lo
  } else if v > hi {
    hi
  } else {
    v
  }
}

/// Computes 3x3 Sobel derivatives Ix, Iy (normalized by 1/8).
fn compute_sobel(
  img : FixedArray[Double],
  w : Int,
  h : Int
) -> (FixedArray[Double], FixedArray[Double]) {
  let n = w * h
  let ix = FixedArray::make(n, 0.0)
  let iy = FixedArray::make(n, 0.0)
  for y = 1; y < h - 1; y = y + 1 {
    let rm = (y - 1) * w
    let r0 = y * w
    let rp = (y + 1) * w
    for x = 1; x < w - 1; x = x + 1 {
      let tl = img[rm + x - 1]
      let tc = img[rm + x]
      let tr = img[rm + x + 1]
      let ml = img[r0 + x - 1]
      let mr = img[r0 + x + 1]
      let bl = img[rp + x - 1]
      let bc = img[rp + x]
      let br = img[rp + x + 1]

      let gx = (tr + 2.0 * mr + br) - (tl + 2.0 * ml + bl)
      let gy = (bl + 2.0 * bc + br) - (tl + 2.0 * tc + tr)
      ix[r0 + x] = gx * 0.125
      iy[r0 + x] = gy * 0.125
    }
  }
  (ix, iy)
}

/// Separable 5x5 Gaussian blur ([1, 4, 6, 4, 1] / 16) for structure tensor smoothing.
fn gaussian_5x5_plane(
  src : FixedArray[Double],
  tmp : FixedArray[Double],
  dst : FixedArray[Double],
  w : Int,
  h : Int
) -> Unit {
  let inv16 = 1.0 / 16.0
  for y = 0; y < h; y = y + 1 {
    let rb = y * w
    for x = 0; x < w; x = x + 1 {
      let xm2 = clamp_i(x - 2, 0, w - 1)
      let xm1 = clamp_i(x - 1, 0, w - 1)
      let xp1 = clamp_i(x + 1, 0, w - 1)
      let xp2 = clamp_i(x + 2, 0, w - 1)
      tmp[rb + x] = (src[rb + xm2] +
      4.0 * src[rb + xm1] +
      6.0 * src[rb + x] +
      4.0 * src[rb + xp1] +
      src[rb + xp2]) *
      inv16
    }
  }

  for y = 0; y < h; y = y + 1 {
    let ym2 = clamp_i(y - 2, 0, h - 1) * w
    let ym1 = clamp_i(y - 1, 0, h - 1) * w
    let y0 = y * w
    let yp1 = clamp_i(y + 1, 0, h - 1) * w
    let yp2 = clamp_i(y + 2, 0, h - 1) * w
    for x = 0; x < w; x = x + 1 {
      dst[y0 + x] = (tmp[ym2 + x] +
      4.0 * tmp[ym1 + x] +
      6.0 * tmp[y0 + x] +
      4.0 * tmp[yp1 + x] +
      tmp[yp2 + x]) *
      inv16
    }
  }
}

/// Computes smoothed structure tensor planes Sxx, Syy, Sxy and derives
/// both Harris response R = det - k * trace^2 and Shi-Tomasi min eigenvalue.
pub fn compute_structure_tensor_maps(
  img : FixedArray[Double],
  w : Int,
  h : Int,
  k_harris : Double
) -> TensorMaps {
  let n = w * h
  let (ix, iy) = compute_sobel(img, w, h)

  let ixx = FixedArray::make(n, 0.0)
  let iyy = FixedArray::make(n, 0.0)
  let ixy = FixedArray::make(n, 0.0)
  for i = 0; i < n; i = i + 1 {
    let vx = ix[i]
    let vy = iy[i]
    ixx[i] = vx * vx
    iyy[i] = vy * vy
    ixy[i] = vx * vy
  }

  let tmp = FixedArray::make(n, 0.0)
  let sxx = FixedArray::make(n, 0.0)
  let syy = FixedArray::make(n, 0.0)
  let sxy = FixedArray::make(n, 0.0)
  gaussian_5x5_plane(ixx, tmp, sxx, w, h)
  gaussian_5x5_plane(iyy, tmp, syy, w, h)
  gaussian_5x5_plane(ixy, tmp, sxy, w, h)

  let harris = FixedArray::make(n, 0.0)
  let shi_tomasi = FixedArray::make(n, 0.0)
  let traces = FixedArray::make(n, 0.0)
  let dets = FixedArray::make(n, 0.0)

  for i = 0; i < n; i = i + 1 {
    let a = sxx[i]
    let b = syy[i]
    let c = sxy[i]
    let tr = a + b
    let det = a * b - c * c
    traces[i] = tr
    dets[i] = det

    // Harris response: det(M) - k * trace(M)^2
    harris[i] = det - k_harris * tr * tr

    // Shi-Tomasi minimum eigenvalue: 0.5 * (tr - sqrt((a - b)^2 + 4 c^2))
    let diff = a - b
    let disc = (diff * diff + 4.0 * c * c).sqrt()
    let lmin = 0.5 * (tr - disc)
    shi_tomasi[i] = if lmin > 0.0 { lmin } else { 0.0 }
  }

  { harris, shi_tomasi, traces, dets }
}
