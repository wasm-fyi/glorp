/// 5-pass variance-guided À-Trous edge-preserving wavelet filter (Schied et al. 2017).

fn filter_variance_3x3(variance : Array[Double], x : Int, y : Int, w : Int, h : Int) -> Double {
  let k : Array[Double] = [0.0625, 0.125, 0.0625, 0.125, 0.25, 0.125, 0.0625, 0.125, 0.0625]
  let mut sum = 0.0
  let mut ki = 0
  for dy = -1; dy <= 1; dy = dy + 1 {
    let ny = if y + dy < 0 { 0 } else if y + dy >= h { h - 1 } else { y + dy }
    for dx = -1; dx <= 1; dx = dx + 1 {
      let nx = if x + dx < 0 { 0 } else if x + dx >= w { w - 1 } else { x + dx }
      sum = sum + variance[ny * w + nx] * k[ki]
      ki = ki + 1
    }
  }
  sum
}

pub fn atrous_denoise_5pass(
  gbuf : Array[GBufferPixel],
  temp_res : TemporalResult,
  w : Int,
  h : Int,
) -> (Array[Vec3], Array[SvgfHistoryPixel], Int) {
  let n_px = w * h
  let h_weights : Array[Double] = [0.0625, 0.25, 0.375, 0.25, 0.0625]
  let steps : Array[Int] = [1, 2, 4, 8, 16]

  let mut cur_c = temp_res.color
  let mut cur_v = temp_res.variance
  let hist_out = temp_res.moments
  let mut taps_accepted = 0

  for pass_idx = 0; pass_idx < 5; pass_idx = pass_idx + 1 {
    let step = steps[pass_idx]
    let next_c = Array::make(n_px, Vec3::zero())
    let next_v = Array::make(n_px, 0.0)

    for py = 0; py < h; py = py + 1 {
      for px = 0; px < w; px = px + 1 {
        let idx = py * w + px
        let p_gb = gbuf[idx]
        if !p_gb.valid || p_gb.mesh_id == 99 {
          next_c[idx] = cur_c[idx]
          next_v[idx] = cur_v[idx]
          continue
        }

        let p_col = cur_c[idx]
        let p_lum = p_col.luminance()
        let g_var = filter_variance_3x3(cur_v, px, py, w, h)
        let phi_l = 4.0 * max_d(g_var, 1.0e-5).sqrt() + 1.0e-4

        let mut sum_c = p_col.scale(0.140625) // (3/8)^2
        let mut sum_v = cur_v[idx] * (0.140625 * 0.140625)
        let mut w_sum = 0.140625

        for ky = -2; ky <= 2; ky = ky + 1 {
          let ny = py + ky * step
          if ny < 0 || ny >= h { continue }
          let hy = h_weights[ky + 2]
          for kx = -2; kx <= 2; kx = kx + 1 {
            if kx == 0 && ky == 0 { continue }
            let nx = px + kx * step
            if nx < 0 || nx >= w { continue }
            let nidx = ny * w + nx
            let q_gb = gbuf[nidx]
            if !q_gb.valid || q_gb.mesh_id == 99 { continue }

            let wz = exp_d(-abs_d(p_gb.depth - q_gb.depth) / (0.65 * step.to_double() + 1.0e-3))
            let wn = pow_int(max_d(0.0, p_gb.normal.dot(q_gb.normal)), 64)
            let q_col = cur_c[nidx]
            let wl = exp_d(-abs_d(p_lum - q_col.luminance()) / phi_l)

            let k_w = hy * h_weights[kx + 2]
            let wgt = k_w * wz * wn * wl
            if wgt > 1.0e-6 {
              sum_c = sum_c.add(q_col.scale(wgt))
              sum_v = sum_v + cur_v[nidx] * wgt * wgt
              w_sum = w_sum + wgt
              taps_accepted = taps_accepted + 1
            }
          }
        }

        let inv_w = 1.0 / max_d(w_sum, 1.0e-6)
        next_c[idx] = sum_c.scale(inv_w)
        next_v[idx] = sum_v * inv_w * inv_w
      }
    }

    // SVGF feeds pass-1 filtered irradiance back into temporal color history
    if pass_idx == 0 {
      for i = 0; i < n_px; i = i + 1 {
        let m = hist_out[i]
        hist_out[i] = { color: next_c[i], m1: m.m1, m2: m.m2, hist_len: m.hist_len }
      }
    }
    cur_c = next_c
    cur_v = next_v
  }

  (cur_c, hist_out, taps_accepted)
}
