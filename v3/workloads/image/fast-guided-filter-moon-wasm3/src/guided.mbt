/// Runs He Fast Guided Filter on guidance `guide_img` and input `input_img`
/// with full radius `radius`, regularization `eps`, and subsampling ratio `subsample`.
pub fn fast_guided_filter(
  guide_img : FixedArray[Double],
  input_img : FixedArray[Double],
  w : Int,
  h : Int,
  radius : Int,
  eps : Double,
  subsample : Int
) -> FixedArray[Double] {
  let (i_sub, sw, sh, r_sub) = if subsample > 1 {
    let (gi, gsw, gsh) = downsample_box(guide_img, w, h, subsample)
    let r = if radius / subsample < 1 { 1 } else { radius / subsample }
    (gi, gsw, gsh, r)
  } else {
    (guide_img, w, h, radius)
  }

  let p_sub = if subsample > 1 {
    let (pi, _, _) = downsample_box(input_img, w, h, subsample)
    pi
  } else {
    input_img
  }

  let n_sub = sw * sh
  let ii_prod = FixedArray::make(n_sub, 0.0)
  let ip_prod = FixedArray::make(n_sub, 0.0)
  for i = 0; i < n_sub; i = i + 1 {
    let iv = i_sub[i]
    ii_prod[i] = iv * iv
    ip_prod[i] = iv * p_sub[i]
  }

  let sat_i = build_sat(i_sub, sw, sh)
  let sat_p = build_sat(p_sub, sw, sh)
  let sat_ii = build_sat(ii_prod, sw, sh)
  let sat_ip = build_sat(ip_prod, sw, sh)

  let mean_i = FixedArray::make(n_sub, 0.0)
  let mean_p = FixedArray::make(n_sub, 0.0)
  let corr_ii = FixedArray::make(n_sub, 0.0)
  let corr_ip = FixedArray::make(n_sub, 0.0)

  box_mean_sat(sat_i, sw, sh, r_sub, mean_i)
  box_mean_sat(sat_p, sw, sh, r_sub, mean_p)
  box_mean_sat(sat_ii, sw, sh, r_sub, corr_ii)
  box_mean_sat(sat_ip, sw, sh, r_sub, corr_ip)

  let a_plane = FixedArray::make(n_sub, 0.0)
  let b_plane = FixedArray::make(n_sub, 0.0)

  for i = 0; i < n_sub; i = i + 1 {
    let mi = mean_i[i]
    let mp = mean_p[i]
    let var_i = corr_ii[i] - mi * mi
    let cov_ip = corr_ip[i] - mi * mp
    let safe_var = if var_i < 0.0 { 0.0 } else { var_i }
    let a = cov_ip / (safe_var + eps)
    a_plane[i] = a
    b_plane[i] = mp - a * mi
  }

  let sat_a = build_sat(a_plane, sw, sh)
  let sat_b = build_sat(b_plane, sw, sh)
  let mean_a_sub = FixedArray::make(n_sub, 0.0)
  let mean_b_sub = FixedArray::make(n_sub, 0.0)
  box_mean_sat(sat_a, sw, sh, r_sub, mean_a_sub)
  box_mean_sat(sat_b, sw, sh, r_sub, mean_b_sub)

  let full_n = w * h
  let mean_a = FixedArray::make(full_n, 0.0)
  let mean_b = FixedArray::make(full_n, 0.0)

  if subsample > 1 {
    upsample_bilinear(mean_a_sub, sw, sh, w, h, mean_a)
    upsample_bilinear(mean_b_sub, sw, sh, w, h, mean_b)
  } else {
    for i = 0; i < full_n; i = i + 1 {
      mean_a[i] = mean_a_sub[i]
      mean_b[i] = mean_b_sub[i]
    }
  }

  let out = FixedArray::make(full_n, 0.0)
  for i = 0; i < full_n; i = i + 1 {
    let v = mean_a[i] * guide_img[i] + mean_b[i]
    out[i] = if v < 0.0 { 0.0 } else if v > 1.0 { 1.0 } else { v }
  }
  out
}
