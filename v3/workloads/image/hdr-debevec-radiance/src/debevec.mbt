// ============================================================================
// Debevec-Malik Radiometric Calibration & Floating-Point HDR Radiance Merge
// ============================================================================

priv struct HdrCalibrationResult {
  g_r : Array[Double]
  g_g : Array[Double]
  g_b : Array[Double]
  hdr : HdrImage
  tonemapped_rgb : Array[Int]
  mean_curve_err : Double
  mean_rad_err : Double
}

fn solve_channel_response(
  stack : ExposureStack,
  samples : Array[Int],
  channel : Int,
  lambda : Double,
) -> Array[Double] {
  let n_pix = samples.length()
  let n_exp = stack.frames.length()
  let rows = n_pix * n_exp + 1 + 254
  let cols = 256 + n_pix

  let a = DenseMatrix::zeros(rows, cols)
  let b = Array::make(rows, 0.0)

  let mut k = 0
  for i = 0; i < n_pix; i = i + 1 {
    let pix = samples[i]
    for j = 0; j < n_exp; j = j + 1 {
      let frame = stack.frames[j]
      let z = if channel == 0 {
        frame.r[pix]
      } else if channel == 1 {
        frame.g[pix]
      } else {
        frame.b[pix]
      }
      let wij = hat_weight(z)
      a.set(k, z, wij)
      a.set(k, 256 + i, -wij)
      b[k] = wij * frame.ln_dt
      k = k + 1
    }
  }

  // Fix scale by setting g(127) = 0
  a.set(k, 127, 1.0)
  b[k] = 0.0
  k = k + 1

  // Smoothness regularization term: lambda * w(z) * (g(z-1) - 2*g(z) + g(z+1)) = 0
  for z = 1; z <= 254; z = z + 1 {
    let wz = lambda * hat_weight(z)
    a.set(k, z - 1, wz)
    a.set(k, z, -2.0 * wz)
    a.set(k, z + 1, wz)
    k = k + 1
  }

  let sol = svd_solve_least_squares(a, b)
  let g = Array::make(256, 0.0)
  for z = 0; z < 256; z = z + 1 {
    g[z] = sol[z]
  }
  g
}

fn merge_channel_radiance(
  stack : ExposureStack,
  g_curve : Array[Double],
  channel : Int,
) -> Array[Double] {
  let n = stack.width * stack.height
  let n_exp = stack.frames.length()
  let rad = Array::make(n, 0.0)

  for i = 0; i < n; i = i + 1 {
    let mut num = 0.0
    let mut den = 0.0
    for j = 0; j < n_exp; j = j + 1 {
      let frame = stack.frames[j]
      let z = if channel == 0 {
        frame.r[i]
      } else if channel == 1 {
        frame.g[i]
      } else {
        frame.b[i]
      }
      let w = hat_weight(z)
      num = num + w * (g_curve[z] - frame.ln_dt)
      den = den + w
    }
    let ln_e = if den > 1.0e-6 { num / den } else { 0.0 }
    rad[i] = @math.exp(ln_e)
  }
  rad
}

fn calibrate_and_merge_hdr(
  gt_hdr : HdrImage,
  stack : ExposureStack,
  samples : Array[Int],
) -> HdrCalibrationResult {
  let lambda = 20.0
  let g_r = solve_channel_response(stack, samples, 0, lambda)
  let g_g = solve_channel_response(stack, samples, 1, lambda)
  let g_b = solve_channel_response(stack, samples, 2, lambda)

  let hdr_r = merge_channel_radiance(stack, g_r, 0)
  let hdr_g = merge_channel_radiance(stack, g_g, 1)
  let hdr_b = merge_channel_radiance(stack, g_b, 2)
  let hdr : HdrImage = { width: stack.width, height: stack.height, r: hdr_r, g: hdr_g, b: hdr_b }

  // Reinhard global luminance tone mapping
  let n = hdr.width * hdr.height
  let mut log_lum_sum = 0.0
  for i = 0; i < n; i = i + 1 {
    let lum = 0.2126 * hdr.r[i] + 0.7152 * hdr.g[i] + 0.0722 * hdr.b[i]
    log_lum_sum = log_lum_sum + @math.ln(1.0e-4 + lum)
  }
  let l_avg = @math.exp(log_lum_sum / n.to_double())
  let key = 0.18 / (if l_avg > 1.0e-5 { l_avg } else { 1.0 })

  let tonemapped = Array::make(n * 3, 0)
  let mut rad_err_sum = 0.0
  // Align scale factor between recovered HDR and GT at midtone median
  let mut scale_sum = 0.0
  for i = 0; i < n; i = i + 1 {
    scale_sum = scale_sum + (@math.ln(gt_hdr.g[i] + 1.0e-4) - @math.ln(hdr.g[i] + 1.0e-4))
  }
  let scale_offset = scale_sum / n.to_double()

  for i = 0; i < n; i = i + 1 {
    let err_g = (@math.ln(hdr.g[i] + 1.0e-4) + scale_offset - @math.ln(gt_hdr.g[i] + 1.0e-4)).abs()
    rad_err_sum = rad_err_sum + err_g

    let sr = hdr.r[i] * key
    let sg = hdr.g[i] * key
    let sb = hdr.b[i] * key
    let tr = sr / (1.0 + sr)
    let tg = sg / (1.0 + sg)
    let tb = sb / (1.0 + sb)

    let gr = (@math.pow(tr, 1.0 / 2.2) * 255.0 + 0.5).to_int()
    let gg = (@math.pow(tg, 1.0 / 2.2) * 255.0 + 0.5).to_int()
    let gb = (@math.pow(tb, 1.0 / 2.2) * 255.0 + 0.5).to_int()

    tonemapped[i * 3 + 0] = clamp_i(gr, 0, 255)
    tonemapped[i * 3 + 1] = clamp_i(gg, 0, 255)
    tonemapped[i * 3 + 2] = clamp_i(gb, 0, 255)
  }

  // Smoothness check on recovered curves
  let mut curve_err = 0.0
  for z = 1; z < 255; z = z + 1 {
    if g_g[z + 1] < g_g[z] - 0.05 {
      curve_err = curve_err + (g_g[z] - g_g[z + 1])
    }
  }

  {
    g_r,
    g_g,
    g_b,
    hdr,
    tonemapped_rgb: tonemapped,
    mean_curve_err: curve_err,
    mean_rad_err: rad_err_sum / n.to_double(),
  }
}
