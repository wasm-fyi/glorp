///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
/// Generates a 96x96 RGB frame with cool/green textured background clutter and a moving,
/// scaling, rotating warm orange-coral elliptical target object.
fn synth_video_frame(frame : FrameRGB, t : Int) -> Unit {
  let tf = t.to_double()
  let obj_cx = 22.0 + tf * 3.1
  let obj_cy = 24.0 + tf * 2.2 + 4.0 * @math.sin(tf * 0.35)
  let scale = 1.0 + tf * 0.04
  let rx = 9.5 * scale
  let ry = 5.5 * scale
  let theta = tf * 0.14
  let ct = @math.cos(theta)
  let st = @math.sin(theta)

  // Distractor blue-teal square moving opposite direction
  let dist_cx = 74.0 - tf * 2.4
  let dist_cy = 68.0 - tf * 1.8

  for y = 0; y < frame.h; y = y + 1 {
    let yf = y.to_double()
    for x = 0; x < frame.w; x = x + 1 {
      let xf = x.to_double()
      let base = (y * frame.w + x) * 3

      // Textured cool sky-slate background
      let checker = if (((x >> 3) + (y >> 3) + t) & 1) == 0 { 14 } else { 0 }
      let mut r = 42 + ((x + y * 2) & 31) + checker
      let mut g = 88 + ((x * 2 + t * 3) & 31)
      let mut b = 132 + ((y * 3 + x) & 47)

      // Distractor cool-cyan patch
      if (xf - dist_cx).abs() < 8.0 && (yf - dist_cy).abs() < 8.0 {
        r = 36
        g = 175
        b = 205
      }

      // Rotated target ellipse in warm orange-amber hue (~15 deg / bin 1)
      let dx = xf - obj_cx
      let dy = yf - obj_cy
      let u = dx * ct + dy * st
      let v = -dx * st + dy * ct
      let norm_r2 = (u * u) / (rx * rx) + (v * v) / (ry * ry)
      if norm_r2 <= 1.0 {
        let shade = (1.0 - 0.35 * norm_r2)
        r = clamp_int((240.0 * shade).to_int(), 0, 255)
        g = clamp_int((108.0 * shade + 10.0 * (u / rx)).to_int(), 0, 255)
        b = clamp_int((28.0 * shade).to_int(), 0, 255)
      }

      frame.data[base] = r
      frame.data[base + 1] = g
      frame.data[base + 2] = b
    }
  }
}

///|
pub fn benchmark() -> UInt64 {
  let w = 96
  let h = 96
  let n_frames = 16
  let n_bins = 16

  let frame : FrameRGB = { w, h, data: FixedArray::make(w * h * 3, 0) }
  let prob = FixedArray::make(w * h, 0.0)

  // Frame 0 initialization and target Hue histogram extraction
  synth_video_frame(frame, 0)
  let init_roi = BBox::new(12, 16, 20, 16)
  let model = build_hue_model(frame, init_roi, n_bins)
  let state = TrackState::new(BBox::new(12, 16, 20, 16))

  let scale_fn : (Double, Double) -> Double = fn(m00, major) {
    let s = 2.0 * (m00 / 256.0).sqrt()
    if s > major * 0.6 { s } else { major * 0.6 }
  }

  let mut digest = 14695981039346656037UL
  for b = 0; b < n_bins; b = b + 1 {
    let bq = (model.bins[b] * 100.0).to_int64()
    digest = mix64(digest, bq.reinterpret_as_uint64())
  }

  for t = 0; t < n_frames; t = t + 1 {
    synth_video_frame(frame, t)
    backproject(frame, model, prob)
    camshift_step(prob, w, h, state, 12, scale_fn)

    let cx_q = (state.cx * 1000.0).to_int64()
    let cy_q = (state.cy * 1000.0).to_int64()
    let maj_q = (state.major * 1000.0).to_int64()
    let min_q = (state.minor * 1000.0).to_int64()
    let ang_q = (state.angle * 10000.0).to_int64()
    let m00_q = state.m00.to_int64()

    digest = mix64(digest, cx_q.reinterpret_as_uint64())
    digest = mix64(digest, cy_q.reinterpret_as_uint64())
    digest = mix64(digest, maj_q.reinterpret_as_uint64())
    digest = mix64(digest, min_q.reinterpret_as_uint64())
    digest = mix64(digest, ang_q.reinterpret_as_uint64())
    digest = mix64(digest, m00_q.reinterpret_as_uint64())
    digest = mix64(digest, state.bbox.x.to_uint64())
    digest = mix64(digest, state.bbox.y.to_uint64())
    digest = mix64(digest, state.bbox.w.to_uint64())
    digest = mix64(digest, state.bbox.h.to_uint64())
  }

  digest
}
