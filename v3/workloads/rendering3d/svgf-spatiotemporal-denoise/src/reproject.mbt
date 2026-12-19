/// SVGF Temporal Reprojection + Luminance Moments (m1, m2) + Variance Estimation.

pub struct SvgfHistoryPixel {
  color : Vec3
  m1 : Double
  m2 : Double
  hist_len : Int
}

pub struct TemporalResult {
  color : Array[Vec3]
  variance : Array[Double]
  moments : Array[SvgfHistoryPixel]
  disocclusions : Int
  spatial_var_fallbacks : Int
}

fn fetch_prev_tap(
  prev_gbuf : Array[GBufferPixel],
  x : Int,
  y : Int,
  w : Int,
  h : Int,
) -> GBufferPixel raise SvgfError {
  if x < 0 || x >= w || y < 0 || y >= h {
    raise DisocclusionOutOfBounds
  }
  prev_gbuf[y * w + x]
}

pub fn temporal_reproject_and_variance(
  gbuf : Array[GBufferPixel],
  prev_gbuf : Array[GBufferPixel]?,
  prev_hist : Array[SvgfHistoryPixel]?,
  w : Int,
  h : Int,
) -> TemporalResult {
  let n_px = w * h
  let out_color = Array::make(n_px, Vec3::zero())
  let out_var = Array::make(n_px, 0.0)
  let out_moments : Array[SvgfHistoryPixel] = Array::make(
    n_px,
    { color: Vec3::zero(), m1: 0.0, m2: 0.0, hist_len: 1 },
  )

  let mut disocclusions = 0
  let mut spatial_var_fallbacks = 0

  for py = 0; py < h; py = py + 1 {
    for px = 0; px < w; px = px + 1 {
      let idx = py * w + px
      let cur = gbuf[idx]
      let cur_lum = cur.noisy_irrad.luminance()
      let cur_m2 = cur_lum * cur_lum

      let mut reprojected = false
      let mut acc_c = Vec3::zero()
      let mut acc_m1 = 0.0
      let mut acc_m2 = 0.0
      let mut acc_len = 0.0

      match (prev_gbuf, prev_hist) {
        (Some(pg), Some(ph)) => {
          if cur.valid {
            let fx = cur.prev_u - 0.5
            let fy = cur.prev_v - 0.5
            let x0 = fx.floor().to_int()
            let y0 = fy.floor().to_int()
            let tx = fx - x0.to_double()
            let ty = fy - y0.to_double()

            let mut w_sum = 0.0
            for dy = 0; dy < 2; dy = dy + 1 {
              let wy = if dy == 0 { 1.0 - ty } else { ty }
              for dx = 0; dx < 2; dx = dx + 1 {
                let wx = if dx == 0 { 1.0 - tx } else { tx }
                let bw = wx * wy
                try {
                  let tap_g = fetch_prev_tap(pg, x0 + dx, y0 + dy, w, h)
                  let same_id = tap_g.valid && tap_g.mesh_id == cur.mesh_id
                  let n_sim = tap_g.normal.dot(cur.normal) > 0.85
                  let d_diff = abs_d(tap_g.depth - cur.depth) / max_d(cur.depth, 0.1)
                  if same_id && n_sim && d_diff < 0.08 {
                    let tidx = (y0 + dy) * w + (x0 + dx)
                    let th = ph[tidx]
                    acc_c = acc_c.add(th.color.scale(bw))
                    acc_m1 = acc_m1 + th.m1 * bw
                    acc_m2 = acc_m2 + th.m2 * bw
                    acc_len = acc_len + th.hist_len.to_double() * bw
                    w_sum = w_sum + bw
                  }
                } catch {
                  _ => ()
                }
              }
            }

            if w_sum > 0.05 {
              let inv_w = 1.0 / w_sum
              acc_c = acc_c.scale(inv_w)
              acc_m1 = acc_m1 * inv_w
              acc_m2 = acc_m2 * inv_w
              acc_len = acc_len * inv_w
              reprojected = true
            } else {
              disocclusions = disocclusions + 1
            }
          }
        }
        _ => ()
      }

      if reprojected {
        let hlen = if (acc_len + 0.5).floor().to_int() + 1 > 32 {
          32
        } else {
          (acc_len + 0.5).floor().to_int() + 1
        }
        let alpha = max_d(0.05, 1.0 / hlen.to_double())
        let alpha_m = max_d(0.10, 1.0 / hlen.to_double())
        let blended_c = acc_c.scale(1.0 - alpha).add(cur.noisy_irrad.scale(alpha))
        let blended_m1 = acc_m1 * (1.0 - alpha_m) + cur_lum * alpha_m
        let blended_m2 = acc_m2 * (1.0 - alpha_m) + cur_m2 * alpha_m
        out_color[idx] = blended_c
        out_moments[idx] = { color: blended_c, m1: blended_m1, m2: blended_m2, hist_len: hlen }
        out_var[idx] = max_d(0.0, blended_m2 - blended_m1 * blended_m1)
      } else {
        out_color[idx] = cur.noisy_irrad
        out_moments[idx] = { color: cur.noisy_irrad, m1: cur_lum, m2: cur_m2, hist_len: 1 }
        out_var[idx] = 0.0
      }
    }
  }

  // Spatial variance fallback for pixels with short temporal history (< 4 frames)
  for py = 0; py < h; py = py + 1 {
    for px = 0; px < w; px = px + 1 {
      let idx = py * w + px
      let mom = out_moments[idx]
      if mom.hist_len < 4 && gbuf[idx].valid {
        spatial_var_fallbacks = spatial_var_fallbacks + 1
        let cur = gbuf[idx]
        let mut s_m1 = 0.0
        let mut s_m2 = 0.0
        let mut w_tot = 0.0
        for dy = -2; dy <= 2; dy = dy + 1 {
          let ny = py + dy
          if ny < 0 || ny >= h { continue }
          for dx = -2; dx <= 2; dx = dx + 1 {
            let nx = px + dx
            if nx < 0 || nx >= w { continue }
            let nidx = ny * w + nx
            let nb = gbuf[nidx]
            if !nb.valid { continue }
            let wn = pow_int(max_d(0.0, cur.normal.dot(nb.normal)), 32)
            let wz = exp_d(-abs_d(cur.depth - nb.depth) * 3.0)
            let wgt = wn * wz
            let lum = out_color[nidx].luminance()
            s_m1 = s_m1 + lum * wgt
            s_m2 = s_m2 + lum * lum * wgt
            w_tot = w_tot + wgt
          }
        }
        if w_tot > 1.0e-5 {
          let em1 = s_m1 / w_tot
          let em2 = s_m2 / w_tot
          let spatial_v = max_d(0.0, em2 - em1 * em1)
          let boost = 4.0 / mom.hist_len.to_double()
          out_var[idx] = max_d(out_var[idx], spatial_v * boost)
        }
      }
    }
  }

  {
    color: out_color,
    variance: out_var,
    moments: out_moments,
    disocclusions,
    spatial_var_fallbacks,
  }
}
