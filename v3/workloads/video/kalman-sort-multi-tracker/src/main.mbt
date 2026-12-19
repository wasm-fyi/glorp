///|
fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

///|
fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

///|
fn rand_unit(rng : Ref[UInt64]) -> Double {
  (splitmix64(rng) >> 11).to_double() / 9007199254740992.0
}

///|
priv struct SimObject {
  start_frame : Int
  end_frame : Int
  x0 : Double
  y0 : Double
  vx : Double
  vy : Double
  ax : Double
  ay : Double
  w0 : Double
  h0 : Double
  dw : Double
  dh : Double
}

///|
fn build_scenario() -> Array[SimObject] {
  [
    { start_frame: 0, end_frame: 39, x0: 40.0, y0: 60.0, vx: 6.2, vy: 1.8, ax: 0.05, ay: 0.0, w0: 36.0, h0: 54.0, dw: 0.3, dh: 0.4 },
    { start_frame: 0, end_frame: 39, x0: 380.0, y0: 75.0, vx: -5.4, vy: 1.5, ax: -0.02, ay: 0.02, w0: 42.0, h0: 48.0, dw: -0.1, dh: 0.1 },
    { start_frame: 0, end_frame: 39, x0: 90.0, y0: 290.0, vx: 4.1, vy: -3.2, ax: 0.0, ay: -0.03, w0: 32.0, h0: 44.0, dw: 0.2, dh: 0.2 },
    { start_frame: 0, end_frame: 28, x0: 210.0, y0: 40.0, vx: 1.6, vy: 4.8, ax: 0.04, ay: 0.0, w0: 46.0, h0: 62.0, dw: 0.0, dh: -0.2 },
    { start_frame: 3, end_frame: 39, x0: 340.0, y0: 260.0, vx: -4.8, vy: -2.4, ax: 0.0, ay: 0.04, w0: 34.0, h0: 50.0, dw: 0.15, dh: 0.15 },
    { start_frame: 6, end_frame: 35, x0: 60.0, y0: 180.0, vx: 5.5, vy: 0.4, ax: -0.04, ay: 0.02, w0: 40.0, h0: 40.0, dw: 0.2, dh: 0.2 },
    { start_frame: 10, end_frame: 39, x0: 280.0, y0: 150.0, vx: -3.2, vy: 2.9, ax: 0.02, ay: -0.02, w0: 28.0, h0: 38.0, dw: 0.1, dh: 0.2 },
    { start_frame: 14, end_frame: 39, x0: 140.0, y0: 310.0, vx: 3.7, vy: -4.1, ax: 0.0, ay: 0.03, w0: 38.0, h0: 52.0, dw: -0.1, dh: 0.0 },
  ]
}

///|
fn synth_frame_detections(
  objs : Array[SimObject],
  frame : Int,
  rng : Ref[UInt64],
) -> Array[Detection] {
  let dets : Array[Detection] = []
  for i = 0; i < objs.length(); i = i + 1 {
    let o = objs[i]
    if frame >= o.start_frame && frame <= o.end_frame {
      // Simulate realistic 10% missed detection dropout (after birth frame)
      if frame > o.start_frame + 1 && rand_unit(rng) < 0.10 {
        continue
      }
      let t = (frame - o.start_frame).to_double()
      let cx = o.x0 + o.vx * t + 0.5 * o.ax * t * t + (rand_unit(rng) - 0.5) * 3.0
      let cy = o.y0 + o.vy * t + 0.5 * o.ay * t * t + (rand_unit(rng) - 0.5) * 3.0
      let w = o.w0 + o.dw * t + (rand_unit(rng) - 0.5) * 2.0
      let h = o.h0 + o.dh * t + (rand_unit(rng) - 0.5) * 2.0
      dets.push({ bbox: { cx, cy, w, h }, score: 0.85 + 0.12 * rand_unit(rng) })
    }
  }
  // Inject occasional spurious clutter & degenerate detection to exercise exception guard
  if frame % 7 == 3 {
    dets.push({
      bbox: {
        cx: 50.0 + rand_unit(rng) * 300.0,
        cy: 50.0 + rand_unit(rng) * 250.0,
        w: 22.0,
        h: 26.0,
      },
      score: 0.41,
    })
  }
  if frame % 13 == 5 {
    dets.push({ bbox: { cx: 100.0, cy: 100.0, w: -1.0, h: 0.0 }, score: 0.10 })
  }
  dets
}

///|
pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0x534f52544b414c4dUL }
  let objs = build_scenario()
  let tracker = SortTracker::new(3, 2, 0.22)
  let mut digest = 14695981039346656037UL

  for frame = 0; frame < 40; frame = frame + 1 {
    let dets = synth_frame_detections(objs, frame, rng)
    let active = tracker.step(dets)
    digest = mix64(digest, active.length().to_uint64())
    for k = 0; k < active.length(); k = k + 1 {
      let (tid, box_) = active[k]
      digest = mix64(digest, tid.to_uint64())
      let qx = (box_.cx * 16.0).to_int().to_uint64()
      let qy = (box_.cy * 16.0).to_int().to_uint64()
      let qw = (box_.w * 16.0).to_int().to_uint64()
      let qh = (box_.h * 16.0).to_int().to_uint64()
      digest = mix64(digest, (qx << 48) ^ (qy << 32) ^ (qw << 16) ^ qh)
    }
  }

  // Exercise singular pivot exception guard cleanly on a rank-deficient matrix
  let sing = FixedArray::make(16, 0.0)
  sing[0] = 1.0
  sing[5] = 1.0
  let _ = invert_4x4(sing) catch {
    SingularInnovation(r) => {
      digest = mix64(digest, (r + 777).to_uint64())
      FixedArray::make(16, 0.0)
    }
    _ => FixedArray::make(16, 0.0)
  }

  // Fold GC pool & trajectory summary into final digest
  digest = mix64(digest, tracker.next_id.to_uint64())
  digest = mix64(digest, tracker.tracks.length().to_uint64())
  digest = mix64(digest, tracker.retired_tracks.length().to_uint64())
  digest = mix64(digest, tracker.rejected_dets.to_uint64())
  digest = mix64(digest, tracker.singular_recoveries.to_uint64())
  for i = 0; i < tracker.tracks.length(); i = i + 1 {
    let tr = tracker.tracks[i]
    digest = mix64(digest, tr.id.to_uint64())
    digest = mix64(digest, tr.history.length().to_uint64())
    digest = mix64(digest, (tr.p[0] * 1000.0).to_int().to_uint64())
  }
  digest
}
