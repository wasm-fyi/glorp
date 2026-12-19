// Jittered Low-Res 3D G-Buffer Generator (Color, Depth, Motion Vectors, Reactive Mask)

struct GBufferFrame {
  width : Int
  height : Int
  jitter_x : Double // in low-res pixels [-0.5, 0.5]
  jitter_y : Double
  color : Array[Color3]
  depth : Array[Double]
  vel_x : Array[Double] // screen-space UV motion (curr - prev)
  vel_y : Array[Double]
  reactive : Array[Double]
}

fn eval_scene_pixel(u : Double, v : Double, t_sec : Double, prev_t : Double) -> (Color3, Double, Double, Double, Double) {
  // Background radial gradient + fine architectural grid (high-frequency detail for Lanczos)
  let gx = u * 18.0 + t_sec * 1.4
  let gy = v * 13.5 - t_sec * 0.8
  let line_x = abs_d(gx - @math.floor(gx + 0.5))
  let line_y = abs_d(gy - @math.floor(gy + 0.5))
  let grid = if line_x < 0.08 || line_y < 0.08 { 0.82 } else { 0.16 }
  let mut col = Color3::new(0.14 + 0.24 * grid, 0.18 + 0.30 * grid, 0.26 + 0.42 * grid)
  let mut depth = 0.92 - 0.12 * v
  let mut prev_u = u + (t_sec - prev_t) * (1.4 / 18.0)
  let mut prev_v = v - (t_sec - prev_t) * (0.8 / 13.5)
  let mut reactive = 0.0

  // Moving foreground metallic-painted sphere with procedural checker rings
  let cx = 0.48 + 0.18 * @math.sin(t_sec * 1.1)
  let cy = 0.52 + 0.10 * @math.cos(t_sec * 1.5)
  let pcx = 0.48 + 0.18 * @math.sin(prev_t * 1.1)
  let pcy = 0.52 + 0.10 * @math.cos(prev_t * 1.5)
  let r = 0.19
  let aspect = 4.0 / 3.0
  let dx = (u - cx) * aspect
  let dy = v - cy
  let d2 = dx * dx + dy * dy
  if d2 < r * r {
    let nz = max_d(0.0, r * r - d2).sqrt() / r
    let nx = dx / r
    let ny = dy / r
    let ndl = max_d(0.08, nx * 0.52 + ny * 0.64 + nz * 0.56)
    let spec = @math.pow(max_d(0.0, nx * 0.32 + ny * 0.48 + nz * 0.82), 20.0)
    let stripe = if @math.sin((nx * 6.0 + ny * 4.0) * 3.14159) > 0.0 { 1.0 } else { 0.45 }
    col = Color3::new(0.92 * stripe * ndl + 0.9 * spec, 0.38 * stripe * ndl + 0.7 * spec, 0.18 * ndl + 0.5 * spec)
    depth = 0.25 + 0.12 * (1.0 - nz)
    prev_u = u - (cx - pcx)
    prev_v = v - (cy - pcy)
  }

  // Secondary rotating diamond prism on the right
  let px2 = 0.74 - 0.10 * @math.cos(t_sec * 0.9)
  let py2 = 0.46 + 0.12 * @math.sin(t_sec * 1.3)
  let ppx2 = 0.74 - 0.10 * @math.cos(prev_t * 0.9)
  let ppy2 = 0.46 + 0.12 * @math.sin(prev_t * 1.3)
  let adx = abs_d((u - px2) * aspect)
  let ady = abs_d(v - py2)
  if adx + ady < 0.16 {
    let d_prism = 0.40 + 0.4 * (adx + ady)
    if d_prism < depth {
      depth = d_prism
      let rim = 1.0 - (adx + ady) / 0.16
      col = Color3::new(0.18 + 0.3 * rim, 0.76 * (0.4 + 0.6 * rim), 0.88)
      prev_u = u - (px2 - ppx2)
      prev_v = v - (py2 - ppy2)
    }
  }

  // Fast emissive holographic wave ribbon -> triggers FSR2 Reactive Mask
  let wave_y = 0.50 + 0.22 * @math.sin(u * 14.0 + t_sec * 4.2)
  let dist_wave = abs_d(v - wave_y)
  if dist_wave < 0.028 {
    let alpha = 1.0 - dist_wave / 0.028
    let glow = Color3::new(0.35, 1.45, 1.95).scale(alpha)
    col = col.scale(1.0 - 0.65 * alpha).add(glow)
    reactive = clamp_d(alpha * 0.95, 0.0, 1.0)
  }

  let vx = u - prev_u
  let vy = v - prev_v
  (col, depth, vx, vy, reactive)
}

fn generate_gbuffer_frame(width : Int, height : Int, frame_idx : Int) -> GBufferFrame {
  let jx = halton_jitter(frame_idx, 2)
  let jy = halton_jitter(frame_idx, 3)
  let t_sec = frame_idx.to_double() * 0.08
  let prev_t = (frame_idx - 1).to_double() * 0.08

  let n = width * height
  let color : Array[Color3] = Array::make(n, Color3::zero())
  let depth : Array[Double] = Array::make(n, 1.0)
  let vel_x : Array[Double] = Array::make(n, 0.0)
  let vel_y : Array[Double] = Array::make(n, 0.0)
  let reactive : Array[Double] = Array::make(n, 0.0)

  for y = 0; y < height; y = y + 1 {
    let v = (y.to_double() + 0.5 + jy) / height.to_double()
    for x = 0; x < width; x = x + 1 {
      let u = (x.to_double() + 0.5 + jx) / width.to_double()
      let (c, d, vx, vy, react) = eval_scene_pixel(u, v, t_sec, prev_t)
      let idx = y * width + x
      color[idx] = c
      depth[idx] = d
      vel_x[idx] = vx
      vel_y[idx] = vy
      reactive[idx] = react
    }
  }

  { width, height, jitter_x: jx, jitter_y: jy, color, depth, vel_x, vel_y, reactive }
}
