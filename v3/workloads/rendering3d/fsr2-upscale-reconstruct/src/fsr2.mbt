// FSR2 Spatiotemporal Upscaler: Depth-Dilated Velocity, Disocclusion, YCoCg Clipping, Lanczos2 & RCAS

struct Fsr2Stats {
  mut disoccluded_pixels : Int
  mut reactive_pixels : Int
  mut clipped_history_samples : Int
  mut dilated_edge_pixels : Int
  mut rcas_sharpened_pixels : Int
  mut mean_history_luma_x1000 : Int64
}

struct Fsr2Context {
  lr_w : Int
  lr_h : Int
  hr_w : Int
  hr_h : Int
  history_color : Array[Color3]
  history_luma_var : Array[Double]
  lock_lifetime : Array[Double]
  prev_depth_hr : Array[Double]
  prev_vel_x_hr : Array[Double]
  prev_vel_y_hr : Array[Double]
  stats : Fsr2Stats
}

fn Fsr2Context::new(lr_w : Int, lr_h : Int, hr_w : Int, hr_h : Int) -> Fsr2Context {
  let n = hr_w * hr_h
  {
    lr_w,
    lr_h,
    hr_w,
    hr_h,
    history_color: Array::make(n, Color3::zero()),
    history_luma_var: Array::make(n, 0.0),
    lock_lifetime: Array::make(n, 0.0),
    prev_depth_hr: Array::make(n, 1.0),
    prev_vel_x_hr: Array::make(n, 0.0),
    prev_vel_y_hr: Array::make(n, 0.0),
    stats: {
      disoccluded_pixels: 0,
      reactive_pixels: 0,
      clipped_history_samples: 0,
      dilated_edge_pixels: 0,
      rcas_sharpened_pixels: 0,
      mean_history_luma_x1000: 0L,
    },
  }
}

fn clamp_idx(v : Int, lo : Int, hi : Int) -> Int {
  if v < lo { lo } else if v > hi { hi } else { v }
}

// Clip history color in YCoCg space toward neighborhood mean inside [box_min, box_max]
fn clip_ycocg_aabb(history : Color3, box_min : Color3, box_max : Color3, mu : Color3) -> (Color3, Bool) {
  let p_clip = Color3::new(
    0.5 * (box_max.r + box_min.r),
    0.5 * (box_max.g + box_min.g),
    0.5 * (box_max.b + box_min.b),
  )
  let e_clip = Color3::new(
    max_d(0.5 * (box_max.r - box_min.r), 1.0e-5),
    max_d(0.5 * (box_max.g - box_min.g), 1.0e-5),
    max_d(0.5 * (box_max.b - box_min.b), 1.0e-5),
  )
  let v_clip = history.sub(p_clip)
  let v_unit = Color3::new(v_clip.r / e_clip.r, v_clip.g / e_clip.g, v_clip.b / e_clip.b)
  let a_unit = max_d(abs_d(v_unit.r), max_d(abs_d(v_unit.g), abs_d(v_unit.b)))
  if a_unit > 1.0 {
    let clipped = p_clip.add(v_clip.scale(1.0 / a_unit))
    // Blend slightly toward mean for stability
    (clipped.lerp(mu, 0.05), true)
  } else {
    (history, false)
  }
}

fn Fsr2Context::accumulate_frame(self : Fsr2Context, gb : GBufferFrame, frame_idx : Int) -> Unit {
  let lr_w = self.lr_w
  let lr_h = self.lr_h
  let hr_w = self.hr_w
  let hr_h = self.hr_h
  let lr_n = lr_w * lr_h
  let hr_n = hr_w * hr_h

  // Step 1: Depth-dilated motion vector + closest depth map at low-res
  let dil_vx : Array[Double] = Array::make(lr_n, 0.0)
  let dil_vy : Array[Double] = Array::make(lr_n, 0.0)
  let dil_depth : Array[Double] = Array::make(lr_n, 1.0)

  for y = 0; y < lr_h; y = y + 1 {
    for x = 0; x < lr_w; x = x + 1 {
      let mut best_d = 2.0
      let mut best_x = x
      let mut best_y = y
      for dy = -1; dy <= 1; dy = dy + 1 {
        let ny = clamp_idx(y + dy, 0, lr_h - 1)
        for dx = -1; dx <= 1; dx = dx + 1 {
          let nx = clamp_idx(x + dx, 0, lr_w - 1)
          let d = gb.depth[ny * lr_w + nx]
          if d < best_d {
            best_d = d
            best_x = nx
            best_y = ny
          }
        }
      }
      let idx = y * lr_w + x
      let bidx = best_y * lr_w + best_x
      dil_vx[idx] = gb.vel_x[bidx]
      dil_vy[idx] = gb.vel_y[bidx]
      dil_depth[idx] = best_d
      if bidx != idx {
        self.stats.dilated_edge_pixels = self.stats.dilated_edge_pixels + 1
      }
    }
  }

  // Step 2: Reproject + Lanczos2 jittered accumulation + YCoCg variance clipping
  let next_history : Array[Color3] = Array::make(hr_n, Color3::zero())
  let next_var : Array[Double] = Array::make(hr_n, 0.0)
  let next_lock : Array[Double] = Array::make(hr_n, 0.0)
  let next_depth_hr : Array[Double] = Array::make(hr_n, 1.0)
  let next_vx_hr : Array[Double] = Array::make(hr_n, 0.0)
  let next_vy_hr : Array[Double] = Array::make(hr_n, 0.0)

  let ratio_x = lr_w.to_double() / hr_w.to_double()
  let ratio_y = lr_h.to_double() / hr_h.to_double()

  for hy = 0; hy < hr_h; hy = hy + 1 {
    let v_hr = (hy.to_double() + 0.5) / hr_h.to_double()
    let fy_lr = v_hr * lr_h.to_double() - 0.5 - gb.jitter_y
    let cy_lr = clamp_idx(@math.floor(fy_lr + 0.5).to_int(), 0, lr_h - 1)

    for hx = 0; hx < hr_w; hx = hx + 1 {
      let u_hr = (hx.to_double() + 0.5) / hr_w.to_double()
      let fx_lr = u_hr * lr_w.to_double() - 0.5 - gb.jitter_x
      let cx_lr = clamp_idx(@math.floor(fx_lr + 0.5).to_int(), 0, lr_w - 1)

      let lr_idx = cy_lr * lr_w + cx_lr
      let vx = dil_vx[lr_idx]
      let vy = dil_vy[lr_idx]
      let cur_depth = dil_depth[lr_idx]
      let react = gb.reactive[lr_idx]

      if react > 0.1 {
        self.stats.reactive_pixels = self.stats.reactive_pixels + 1
      }

      // Compute 3x3 YCoCg moments (mean & std-dev) for color clamping
      let mut m1 = Color3::zero()
      let mut m2 = Color3::zero()
      let mut bmin = Color3::new(1.0e9, 1.0e9, 1.0e9)
      let mut bmax = Color3::new(-1.0e9, -1.0e9, -1.0e9)

      for dy = -1; dy <= 1; dy = dy + 1 {
        let sy = clamp_idx(cy_lr + dy, 0, lr_h - 1)
        for dx = -1; dx <= 1; dx = dx + 1 {
          let sx = clamp_idx(cx_lr + dx, 0, lr_w - 1)
          let yc = rgb_to_ycocg(gb.color[sy * lr_w + sx])
          m1 = m1.add(yc)
          m2 = m2.add(yc.mul(yc))
          bmin = bmin.min(yc)
          bmax = bmax.max(yc)
        }
      }
      let mu = m1.scale(1.0 / 9.0)
      let var_c = Color3::new(
        max_d(0.0, m2.r / 9.0 - mu.r * mu.r),
        max_d(0.0, m2.g / 9.0 - mu.g * mu.g),
        max_d(0.0, m2.b / 9.0 - mu.b * mu.b),
      )
      let sigma = Color3::new(var_c.r.sqrt(), var_c.g.sqrt(), var_c.b.sqrt())
      let gamma = 1.25 - 0.65 * react
      let clip_min = bmin.max(mu.sub(sigma.scale(gamma)))
      let clip_max = bmax.min(mu.add(sigma.scale(gamma)))

      // Lanczos-2 sub-pixel accumulation over 4x4 low-res support around jittered sample
      let mut upsampled = Color3::zero()
      let mut lanczos_w_sum = 0.0
      let base_ix = @math.floor(fx_lr).to_int()
      let base_iy = @math.floor(fy_lr).to_int()

      for dy = -1; dy <= 2; dy = dy + 1 {
        let sy = clamp_idx(base_iy + dy, 0, lr_h - 1)
        let dist_y = (sy.to_double() - fy_lr) * (1.0 / max_d(ratio_y, 0.5)) * 0.5
        for dx = -1; dx <= 2; dx = dx + 1 {
          let sx = clamp_idx(base_ix + dx, 0, lr_w - 1)
          let dist_x = (sx.to_double() - fx_lr) * (1.0 / max_d(ratio_x, 0.5)) * 0.5
          let d2 = dist_x * dist_x + dist_y * dist_y
          if d2 < 4.0 {
            let w = lanczos2(d2.sqrt()) * lanczos2_approx(d2) * 0.5 + lanczos2(d2.sqrt()) * 0.5
            if w > 0.0 {
              upsampled = upsampled.add(gb.color[sy * lr_w + sx].scale(w))
              lanczos_w_sum = lanczos_w_sum + w
            }
          }
        }
      }
      let cur_upsampled = if lanczos_w_sum > 1.0e-5 {
        upsampled.scale(1.0 / lanczos_w_sum).clamp(ycocg_to_rgb(bmin), ycocg_to_rgb(bmax))
      } else {
        gb.color[lr_idx]
      }

      // Reproject previous high-res history via bilinear sampling at (u_hr - vx, v_hr - vy)
      let prev_u = u_hr - vx
      let prev_v = v_hr - vy
      let hidx = hy * hr_w + hx
      let in_bounds = prev_u >= 0.0 && prev_u <= 1.0 && prev_v >= 0.0 && prev_v <= 1.0 && frame_idx > 0

      let mut final_col = cur_upsampled
      let mut lock_life = 0.0
      let mut luma_var = 0.0

      if in_bounds {
        let px_f = clamp_d(prev_u * hr_w.to_double() - 0.5, 0.0, (hr_w - 1).to_double())
        let py_f = clamp_d(prev_v * hr_h.to_double() - 0.5, 0.0, (hr_h - 1).to_double())
        let x0 = @math.floor(px_f).to_int()
        let y0 = @math.floor(py_f).to_int()
        let x1 = clamp_idx(x0 + 1, 0, hr_w - 1)
        let y1 = clamp_idx(y0 + 1, 0, hr_h - 1)
        let tx = px_f - x0.to_double()
        let ty = py_f - y0.to_double()

        let c00 = self.history_color[y0 * hr_w + x0]
        let c10 = self.history_color[y0 * hr_w + x1]
        let c01 = self.history_color[y1 * hr_w + x0]
        let c11 = self.history_color[y1 * hr_w + x1]
        let hist_rgb = c00.lerp(c10, tx).lerp(c01.lerp(c11, tx), ty)

        let prev_d = self.prev_depth_hr[y0 * hr_w + x0]
        let prev_vx = self.prev_vel_x_hr[y0 * hr_w + x0]
        let prev_vy = self.prev_vel_y_hr[y0 * hr_w + x0]

        // Disocclusion test: depth jump OR velocity discontinuity
        let depth_diff = abs_d(cur_depth - prev_d)
        let vel_diff = ((vx - prev_vx) * (vx - prev_vx) + (vy - prev_vy) * (vy - prev_vy)).sqrt()
        let disoccluded = depth_diff > 0.08 || vel_diff > 0.04

        if disoccluded {
          self.stats.disoccluded_pixels = self.stats.disoccluded_pixels + 1
          final_col = cur_upsampled
          lock_life = 0.0
          luma_var = 0.25
        } else {
          let (clipped_yc, was_clipped) = clip_ycocg_aabb(rgb_to_ycocg(hist_rgb), clip_min, clip_max, mu)
          if was_clipped {
            self.stats.clipped_history_samples = self.stats.clipped_history_samples + 1
          }
          let clipped_rgb = ycocg_to_rgb(clipped_yc)

          let prev_lock = self.lock_lifetime[y0 * hr_w + x0]
          let max_accum = if react > 0.05 { 0.45 * (1.0 - react) + 0.1 } else { 0.90 }
          let hist_weight = clamp_d(max_accum * (0.75 + 0.25 * min_d(prev_lock, 1.0)), 0.1, 0.92)
          final_col = cur_upsampled.lerp(clipped_rgb, hist_weight)
          lock_life = min_d(1.0, prev_lock + 0.25) * (1.0 - react)
          let dl = abs_d(cur_upsampled.luma() - clipped_rgb.luma())
          luma_var = self.history_luma_var[y0 * hr_w + x0] * 0.7 + dl * 0.3
        }
      } else {
        self.stats.disoccluded_pixels = self.stats.disoccluded_pixels + 1
      }

      next_history[hidx] = final_col
      next_var[hidx] = luma_var
      next_lock[hidx] = lock_life
      next_depth_hr[hidx] = cur_depth
      next_vx_hr[hidx] = vx
      next_vy_hr[hidx] = vy
    }
  }

  for i = 0; i < hr_n; i = i + 1 {
    self.history_color[i] = next_history[i]
    self.history_luma_var[i] = next_var[i]
    self.lock_lifetime[i] = next_lock[i]
    self.prev_depth_hr[i] = next_depth_hr[i]
    self.prev_vel_x_hr[i] = next_vx_hr[i]
    self.prev_vel_y_hr[i] = next_vy_hr[i]
  }
}

// RCAS (Robust Contrast Adaptive Sharpening) post-pass on reconstructed high-res frame
fn apply_rcas_and_tonemap(ctx : Fsr2Context, sharpness : Double) -> @buffer.Buffer {
  let w = ctx.hr_w
  let h = ctx.hr_h
  let buf = @buffer.new(size_hint=w * h * 4)
  let mut luma_sum = 0.0

  for y = 0; y < h; y = y + 1 {
    let ym = clamp_idx(y - 1, 0, h - 1)
    let yp = clamp_idx(y + 1, 0, h - 1)
    for x = 0; x < w; x = x + 1 {
      let xm = clamp_idx(x - 1, 0, w - 1)
      let xp = clamp_idx(x + 1, 0, w - 1)

      let c = ctx.history_color[y * w + x]
      let n = ctx.history_color[ym * w + x]
      let s = ctx.history_color[yp * w + x]
      let w_col = ctx.history_color[y * w + xm]
      let e = ctx.history_color[y * w + xp]

      let mn = n.min(s).min(w_col).min(e).min(c)
      let mx = n.max(s).max(w_col).max(e).max(c)

      let min_g = mn.luma()
      let max_g = mx.luma()
      let amp = clamp_d(min_d(min_g, max_d(0.0, 2.0 - max_g)) / max_d(max_g, 1.0e-4), 0.0, 1.0).sqrt()
      let w_sharpen = -amp * sharpness * 0.25
      let denom = 1.0 + 4.0 * w_sharpen
      let sharp = if abs_d(w_sharpen) > 1.0e-4 {
        ctx.stats.rcas_sharpened_pixels = ctx.stats.rcas_sharpened_pixels + 1
        let sum_nb = n.add(s).add(w_col).add(e)
        c.add(sum_nb.scale(w_sharpen)).scale(1.0 / max_d(denom, 1.0e-4)).clamp(mn, mx)
      } else {
        c
      }

      luma_sum = luma_sum + sharp.luma()

      let aces = fn(v : Double) -> Byte {
        let mapped = clamp_d((v * (2.51 * v + 0.03)) / (v * (2.43 * v + 0.59) + 0.14), 0.0, 1.0)
        (@math.pow(mapped, 1.0 / 2.2) * 255.0 + 0.5).to_int().to_byte()
      }
      buf.write_byte(aces(sharp.r))
      buf.write_byte(aces(sharp.g))
      buf.write_byte(aces(sharp.b))
      buf.write_byte(b'\xFF')
    }
  }

  ctx.stats.mean_history_luma_x1000 = (luma_sum / (w * h).to_double() * 1000.0).to_int64()
  buf
}
