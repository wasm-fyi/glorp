// Benchmark Entrypoint: Retained SVG SMIL Keyframe + Cubic-Bezier + RK4 Spring Engine

fn mix64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn qf(v : Double, scale : Double) -> UInt64 {
  (v * scale).round().to_int64().reinterpret_as_uint64()
}

fn make_node(
  id : String,
  parent_idx : Int,
  tx : Double,
  ty : Double,
  pts : Array[Double],
) -> AnimNode {
  {
    id,
    parent_idx,
    tx,
    ty,
    sx: 1.0,
    sy: 1.0,
    rot: 0.0,
    opacity: 1.0,
    stroke_w: 2.0,
    col_r: 32.0,
    col_g: 120.0,
    col_b: 220.0,
    base_tx: tx,
    base_ty: ty,
    base_sx: 1.0,
    base_sy: 1.0,
    base_rot: 0.0,
    base_opacity: 1.0,
    base_stroke_w: 2.0,
    base_r: 32.0,
    base_g: 120.0,
    base_b: 220.0,
    path_pts: pts,
    world_x: tx,
    world_y: ty,
  }
}

pub fn benchmark() -> UInt64 {
  let ease_out_back : CubicBezier = { x1: 0.34, y1: 1.56, x2: 0.64, y2: 1.0 }
  let ease_in_out : CubicBezier = { x1: 0.42, y1: 0.0, x2: 0.58, y2: 1.0 }
  let snap_curve : CubicBezier = { x1: 0.85, y1: 0.0, x2: 0.15, y2: 1.0 }

  let nodes : Array[AnimNode] = [
    make_node("root-rig", -1, 400.0, 300.0, [0.0, 0.0, 120.0, 0.0, 120.0, 80.0, 0.0, 80.0]),
    make_node("orbit-arm", 0, 80.0, 0.0, [-15.0, -15.0, 15.0, -15.0, 15.0, 15.0, -15.0, 15.0]),
    make_node("satellite", 1, 36.0, 12.0, [0.0, -12.0, 10.0, 8.0, -10.0, 8.0, 0.0, -12.0]),
    make_node("drawer-card", 0, -180.0, 110.0, [0.0, 0.0, 200.0, 0.0, 200.0, 120.0, 0.0, 120.0]),
    make_node("morph-badge", 3, 24.0, 24.0, [0.0, 12.0, 12.0, 0.0, 24.0, 12.0, 12.0, 24.0]),
    make_node("pulse-ring", 0, 0.0, 0.0, [20.0, 0.0, 0.0, 20.0, -20.0, 0.0, 0.0, -20.0]),
  ]

  let tracks : Array[KeyframeTrack] = [
    {
      node_idx: 0,
      prop: RotateDeg,
      begin_sec: 0.0,
      dur_sec: 1.2,
      repeat_count: 2.5,
      fill_mode: Freeze,
      additive: Replace,
      accumulate: true,
      calc_mode: Spline([ease_in_out, snap_curve]),
      values: [0.0, 90.0, 180.0],
      key_times: [0.0, 0.45, 1.0],
    },
    {
      node_idx: 1,
      prop: RotateDeg,
      begin_sec: 0.1,
      dur_sec: 0.8,
      repeat_count: 4.0,
      fill_mode: Freeze,
      additive: Sum,
      accumulate: false,
      calc_mode: Linear,
      values: [0.0, -120.0, 240.0, 0.0],
      key_times: [0.0, 0.3, 0.75, 1.0],
    },
    {
      node_idx: 2,
      prop: ScaleX,
      begin_sec: 0.0,
      dur_sec: 1.0,
      repeat_count: 3.0,
      fill_mode: Remove,
      additive: Replace,
      accumulate: false,
      calc_mode: Spline([ease_out_back, ease_in_out]),
      values: [0.8, 1.45, 1.0],
      key_times: [0.0, 0.5, 1.0],
    },
    {
      node_idx: 2,
      prop: ScaleY,
      begin_sec: 0.0,
      dur_sec: 1.0,
      repeat_count: 3.0,
      fill_mode: Remove,
      additive: Replace,
      accumulate: false,
      calc_mode: Spline([ease_out_back, ease_in_out]),
      values: [0.8, 1.45, 1.0],
      key_times: [0.0, 0.5, 1.0],
    },
    {
      node_idx: 3,
      prop: Opacity,
      begin_sec: 0.0,
      dur_sec: 1.5,
      repeat_count: 2.0,
      fill_mode: Freeze,
      additive: Replace,
      accumulate: false,
      calc_mode: Paced,
      values: [0.25, 0.95, 0.6, 1.0],
      key_times: [],
    },
    {
      node_idx: 4,
      prop: ColorR,
      begin_sec: 0.2,
      dur_sec: 1.0,
      repeat_count: 3.0,
      fill_mode: Freeze,
      additive: Replace,
      accumulate: false,
      calc_mode: Steps(5, true),
      values: [30.0, 245.0],
      key_times: [0.0, 1.0],
    },
    {
      node_idx: 4,
      prop: ColorG,
      begin_sec: 0.0,
      dur_sec: 1.2,
      repeat_count: 2.5,
      fill_mode: Freeze,
      additive: Replace,
      accumulate: false,
      calc_mode: Discrete,
      values: [80.0, 190.0, 120.0],
      key_times: [0.0, 0.4, 1.0],
    },
    {
      node_idx: 4,
      prop: ColorB,
      begin_sec: 0.0,
      dur_sec: 1.2,
      repeat_count: 2.5,
      fill_mode: Freeze,
      additive: Replace,
      accumulate: false,
      calc_mode: Linear,
      values: [220.0, 65.0, 210.0],
      key_times: [0.0, 0.5, 1.0],
    },
    {
      node_idx: 5,
      prop: StrokeWidth,
      begin_sec: 0.0,
      dur_sec: 0.9,
      repeat_count: 4.0,
      fill_mode: Freeze,
      additive: Sum,
      accumulate: true,
      calc_mode: Spline([ease_in_out, ease_out_back]),
      values: [0.5, 4.0, 1.2],
      key_times: [0.0, 0.4, 1.0],
    },
  ]

  let morphs : Array[PathMorphTrack] = [
    {
      node_idx: 4,
      begin_sec: 0.0,
      dur_sec: 1.5,
      repeat_count: 2.0,
      bezier: ease_out_back,
      key_poses: [
        [0.0, 12.0, 12.0, 0.0, 24.0, 12.0, 12.0, 24.0],
        [2.0, 2.0, 22.0, 2.0, 22.0, 22.0, 2.0, 22.0],
        [-4.0, 10.0, 12.0, -6.0, 28.0, 10.0, 12.0, 28.0],
      ],
    },
    {
      node_idx: 5,
      begin_sec: 0.0,
      dur_sec: 1.0,
      repeat_count: 3.0,
      bezier: snap_curve,
      key_poses: [
        [20.0, 0.0, 0.0, 20.0, -20.0, 0.0, 0.0, -20.0],
        [32.0, 8.0, -8.0, 32.0, -32.0, -8.0, 8.0, -32.0],
      ],
    },
  ]

  let springs : Array[SpringTrack] = [
    {
      node_idx: 3,
      prop: TranslateX,
      spring: {
        pos: -180.0,
        vel: 0.0,
        target: 40.0,
        stiffness: 180.0,
        damping: 14.0,
        mass: 1.2,
      },
      retarget_times: [
        (0.45, 110.0, 45.0),
        (1.05, -20.0, -80.0),
        (1.85, 65.0, 30.0),
      ],
      next_retarget_idx: 0,
    },
    {
      node_idx: 3,
      prop: TranslateY,
      spring: {
        pos: 110.0,
        vel: 0.0,
        target: 20.0,
        stiffness: 150.0,
        damping: 12.0,
        mass: 1.0,
      },
      retarget_times: [
        (0.65, -45.0, -35.0),
        (1.50, 15.0, 60.0),
      ],
      next_retarget_idx: 0,
    },
  ]

  let mut h : UInt64 = 0xcbf29ce484222325UL
  let dt = 1.0 / 60.0
  let total_frames = 180

  for frame = 0; frame < total_frames; frame = frame + 1 {
    let t_sec = frame.to_double() * dt
    step_timeline(nodes, tracks, morphs, springs, t_sec, dt)
    for i = 0; i < nodes.length(); i = i + 1 {
      let nd = nodes[i]
      h = mix64(h, qf(nd.world_x, 1000.0))
      h = mix64(h, qf(nd.world_y, 1000.0))
      h = mix64(h, qf(nd.rot, 1000.0))
      h = mix64(h, qf(nd.sx, 10000.0))
      h = mix64(h, qf(nd.sy, 10000.0))
      h = mix64(h, qf(nd.opacity, 10000.0))
      h = mix64(h, qf(nd.stroke_w, 1000.0))
      h = mix64(h, qf(nd.col_r, 100.0))
      h = mix64(h, qf(nd.col_g, 100.0))
      h = mix64(h, qf(nd.col_b, 100.0))
      for k = 0; k < nd.path_pts.length(); k = k + 2 {
        h = mix64(h, qf(nd.path_pts[k], 1000.0))
      }
    }
  }
  h
}
