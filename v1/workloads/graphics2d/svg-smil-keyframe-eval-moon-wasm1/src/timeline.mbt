// Retained WasmGC Scene Nodes & SMIL Keyframe Timeline Evaluator

pub enum CalcMode {
  Linear
  Discrete
  Paced
  Spline(Array[CubicBezier])
  Steps(Int, Bool)
}

pub enum FillMode {
  Freeze
  Remove
}

pub enum AdditiveMode {
  Replace
  Sum
}

pub enum TargetProp {
  TranslateX
  TranslateY
  ScaleX
  ScaleY
  RotateDeg
  Opacity
  StrokeWidth
  ColorR
  ColorG
  ColorB
}

pub struct KeyframeTrack {
  node_idx : Int
  prop : TargetProp
  begin_sec : Double
  dur_sec : Double
  repeat_count : Double
  fill_mode : FillMode
  additive : AdditiveMode
  accumulate : Bool
  calc_mode : CalcMode
  values : Array[Double]
  key_times : Array[Double]
}

pub struct PathMorphTrack {
  node_idx : Int
  begin_sec : Double
  dur_sec : Double
  repeat_count : Double
  bezier : CubicBezier
  key_poses : Array[Array[Double]]
}

pub struct SpringTrack {
  node_idx : Int
  prop : TargetProp
  spring : SpringState
  retarget_times : Array[(Double, Double, Double)] // (time_sec, new_target, velocity_impulse)
  mut next_retarget_idx : Int
}

pub struct AnimNode {
  id : String
  parent_idx : Int
  mut tx : Double
  mut ty : Double
  mut sx : Double
  mut sy : Double
  mut rot : Double
  mut opacity : Double
  mut stroke_w : Double
  mut col_r : Double
  mut col_g : Double
  mut col_b : Double
  base_tx : Double
  base_ty : Double
  base_sx : Double
  base_sy : Double
  base_rot : Double
  base_opacity : Double
  base_stroke_w : Double
  base_r : Double
  base_g : Double
  base_b : Double
  path_pts : Array[Double]
  mut world_x : Double
  mut world_y : Double
}

pub fn AnimNode::reset_base(self : AnimNode) -> Unit {
  self.tx = self.base_tx
  self.ty = self.base_ty
  self.sx = self.base_sx
  self.sy = self.base_sy
  self.rot = self.base_rot
  self.opacity = self.base_opacity
  self.stroke_w = self.base_stroke_w
  self.col_r = self.base_r
  self.col_g = self.base_g
  self.col_b = self.base_b
}

fn apply_prop(node : AnimNode, prop : TargetProp, val : Double, additive : AdditiveMode) -> Unit {
  let add = match additive {
    Sum => true
    Replace => false
  }
  match prop {
    TranslateX => node.tx = if add { node.tx + val } else { val }
    TranslateY => node.ty = if add { node.ty + val } else { val }
    ScaleX => node.sx = if add { node.sx * val } else { val }
    ScaleY => node.sy = if add { node.sy * val } else { val }
    RotateDeg => node.rot = if add { node.rot + val } else { val }
    Opacity => node.opacity = if add { node.opacity + val } else { val }
    StrokeWidth => node.stroke_w = if add { node.stroke_w + val } else { val }
    ColorR => node.col_r = if add { node.col_r + val } else { val }
    ColorG => node.col_g = if add { node.col_g + val } else { val }
    ColorB => node.col_b = if add { node.col_b + val } else { val }
  }
}

fn compute_paced_times(values : Array[Double]) -> Array[Double] {
  let n = values.length()
  let times = Array::make(n, 0.0)
  if n <= 1 {
    return times
  }
  let mut total = 0.0
  let cum = Array::make(n, 0.0)
  for i = 1; i < n; i = i + 1 {
    total = total + abs_d(values[i] - values[i - 1])
    cum[i] = total
  }
  if total < 1.0e-12 {
    for i = 0; i < n; i = i + 1 {
      times[i] = i.to_double() / (n - 1).to_double()
    }
  } else {
    for i = 0; i < n; i = i + 1 {
      times[i] = cum[i] / total
    }
  }
  times
}

fn sample_keyframe_track(track : KeyframeTrack, time_sec : Double) -> Double? {
  if time_sec < track.begin_sec || track.dur_sec <= 0.0 || track.values.length() == 0 {
    return None
  }
  let elapsed = time_sec - track.begin_sec
  let total_dur = track.dur_sec * track.repeat_count
  let mut cycle_idx = 0
  let mut u = 0.0

  if elapsed >= total_dur {
    match track.fill_mode {
      Remove => return None
      Freeze => {
        let rep_floor = track.repeat_count.floor()
        let frac = track.repeat_count - rep_floor
        if frac < 1.0e-9 && rep_floor >= 1.0 {
          cycle_idx = rep_floor.to_int() - 1
          u = 1.0
        } else {
          cycle_idx = rep_floor.to_int()
          u = frac
        }
      }
    }
  } else {
    let raw_cycles = elapsed / track.dur_sec
    cycle_idx = raw_cycles.floor().to_int()
    u = raw_cycles - cycle_idx.to_double()
  }

  let n = track.values.length()
  if n == 1 {
    return Some(track.values[0])
  }

  let times = match track.calc_mode {
    Paced => compute_paced_times(track.values)
    _ => track.key_times
  }

  let mut seg = n - 2
  for i = 0; i < n - 1; i = i + 1 {
    if u <= times[i + 1] || i == n - 2 {
      seg = i
      break
    }
  }

  let t0 = times[seg]
  let t1 = times[seg + 1]
  let span = t1 - t0
  let local_t = if span <= 1.0e-12 {
    1.0
  } else {
    let r = (u - t0) / span
    if r < 0.0 { 0.0 } else if r > 1.0 { 1.0 } else { r }
  }

  let eased = match track.calc_mode {
    Discrete => if local_t >= 1.0 { 1.0 } else { 0.0 }
    Linear | Paced => local_t
    Spline(beziers) =>
      if seg < beziers.length() {
        beziers[seg].eval(local_t)
      } else {
        local_t
      }
    Steps(cnt, js) => eval_steps(local_t, cnt, js)
  }

  let v0 = track.values[seg]
  let v1 = track.values[seg + 1]
  let mut val = v0 + (v1 - v0) * eased
  if track.accumulate && cycle_idx > 0 {
    val = val + cycle_idx.to_double() * (track.values[n - 1] - track.values[0])
  }
  Some(val)
}

fn eval_path_morph(track : PathMorphTrack, time_sec : Double, out_pts : Array[Double]) -> Unit {
  if time_sec < track.begin_sec || track.key_poses.length() < 2 {
    return
  }
  let elapsed = time_sec - track.begin_sec
  let total_dur = track.dur_sec * track.repeat_count
  let u = if elapsed >= total_dur {
    1.0
  } else {
    let raw = elapsed / track.dur_sec
    raw - raw.floor()
  }
  let n_poses = track.key_poses.length()
  let scaled = u * (n_poses - 1).to_double()
  let seg = {
    let s = scaled.floor().to_int()
    if s >= n_poses - 1 { n_poses - 2 } else { s }
  }
  let local_t = scaled - seg.to_double()
  let w = track.bezier.eval(local_t)
  let p0 = track.key_poses[seg]
  let p1 = track.key_poses[seg + 1]
  let cnt = if p0.length() < p1.length() { p0.length() } else { p1.length() }
  let lim = if cnt < out_pts.length() { cnt } else { out_pts.length() }
  for i = 0; i < lim; i = i + 1 {
    out_pts[i] = p0[i] + (p1[i] - p0[i]) * w
  }
}

pub fn step_timeline(
  nodes : Array[AnimNode],
  tracks : Array[KeyframeTrack],
  morphs : Array[PathMorphTrack],
  springs : Array[SpringTrack],
  t_sec : Double,
  dt_sec : Double,
) -> Unit {
  for i = 0; i < nodes.length(); i = i + 1 {
    nodes[i].reset_base()
  }

  for i = 0; i < tracks.length(); i = i + 1 {
    let tr = tracks[i]
    match sample_keyframe_track(tr, t_sec) {
      Some(v) => apply_prop(nodes[tr.node_idx], tr.prop, v, tr.additive)
      None => ()
    }
  }

  for i = 0; i < morphs.length(); i = i + 1 {
    let m = morphs[i]
    eval_path_morph(m, t_sec, nodes[m.node_idx].path_pts)
  }

  // Advance RK4 springs with sub-stepping (4 substeps per frame)
  let sub_dt = dt_sec * 0.25
  for i = 0; i < springs.length(); i = i + 1 {
    let sp = springs[i]
    while sp.next_retarget_idx < sp.retarget_times.length() {
      let (rt, new_tgt, imp) = sp.retarget_times[sp.next_retarget_idx]
      if t_sec >= rt {
        sp.spring.target = new_tgt
        sp.spring.vel = sp.spring.vel + imp
        sp.next_retarget_idx = sp.next_retarget_idx + 1
      } else {
        break
      }
    }
    for _s = 0; _s < 4; _s = _s + 1 {
      sp.spring.rk4_step(sub_dt)
    }
    apply_prop(nodes[sp.node_idx], sp.prop, sp.spring.pos, Replace)
  }

  // Forward kinematics pass over retained parent->child WasmGC node hierarchy
  let deg_to_rad = 3.141592653589793 / 180.0
  for i = 0; i < nodes.length(); i = i + 1 {
    let nd = nodes[i]
    if nd.parent_idx < 0 {
      nd.world_x = nd.tx
      nd.world_y = nd.ty
    } else {
      let p = nodes[nd.parent_idx]
      let rad = p.rot * deg_to_rad
      let c = @math.cos(rad)
      let s = @math.sin(rad)
      let lx = nd.tx * p.sx
      let ly = nd.ty * p.sy
      nd.world_x = p.world_x + c * lx - s * ly
      nd.world_y = p.world_y + s * lx + c * ly
    }
  }
}
