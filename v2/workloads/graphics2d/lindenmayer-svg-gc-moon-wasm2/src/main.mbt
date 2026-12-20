priv enum LNode {
  Forward(Double, Double) // length, stroke width
  Turn(Double)            // delta radians
  Branch(LNode)           // isolated push/pop subtree
  Apex(Int, Double)       // age/species id, length
  Leaf(Double, Int)       // scale, tint
  Seq(@list.List[LNode])
}

priv struct Pose {
  x : Double
  y : Double
  angle : Double
  depth : Int
}

priv struct SvgStroke {
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
  width : Double
  kind : Int
}

priv enum SvgScene {
  StrokeNode(SvgStroke)
  GroupNode(Int, @list.List[SvgScene])
}

priv struct RenderStats {
  mut min_x : Double
  mut min_y : Double
  mut max_x : Double
  mut max_y : Double
  mut total_len : Double
  mut stroke_count : Int
  mut leaf_count : Int
}

fn RenderStats::new() -> RenderStats {
  {
    min_x: 1.0e9,
    min_y: 1.0e9,
    max_x: -1.0e9,
    max_y: -1.0e9,
    total_len: 0.0,
    stroke_count: 0,
    leaf_count: 0,
  }
}

fn RenderStats::include_pt(self : RenderStats, x : Double, y : Double) -> Unit {
  if x < self.min_x {
    self.min_x = x
  }
  if y < self.min_y {
    self.min_y = y
  }
  if x > self.max_x {
    self.max_x = x
  }
  if y > self.max_y {
    self.max_y = y
  }
}

fn rewrite_botanical(node : LNode, seed : Int) -> LNode {
  match node {
    Forward(len, w) => Forward(len * 1.12, w * 1.06)
    Turn(a) => Turn(a)
    Branch(inner) => Branch(rewrite_botanical(inner, seed + 17))
    Leaf(s, tint) => Leaf(s * 1.05, tint)
    Seq(items) => Seq(items.map(fn(child) { rewrite_botanical(child, seed + 31) }))
    Apex(kind, len) => {
      let jitter = ((seed * 1103515245 + 12345) & 0xff).to_double() / 255.0 - 0.5
      if kind == 0 {
        // Monopodial botanical tree rule
        let a1 = 0.44 + jitter * 0.08
        let a2 = -0.39 + jitter * 0.08
        let w = len * 0.14
        Seq(
          @list.List([
            Forward(len, w),
            Branch(
              Seq(
                @list.List([
                  Turn(a1),
                  Apex(1, len * 0.72),
                  Leaf(len * 0.42, 1),
                ]),
              ),
            ),
            Branch(
              Seq(
                @list.List([
                  Turn(a2),
                  Apex(0, len * 0.76),
                  Leaf(len * 0.38, 2),
                ]),
              ),
            ),
            Turn(0.05),
            Apex(0, len * 0.68),
          ]),
        )
      } else {
        // Secondary lateral shoot with alternating phyllotaxis
        let w = len * 0.12
        Seq(
          @list.List([
            Forward(len * 0.85, w),
            Branch(
              Seq(
                @list.List([
                  Turn(0.52 + jitter * 0.06),
                  Leaf(len * 0.55, 3),
                  Apex(1, len * 0.64),
                ]),
              ),
            ),
            Turn(-0.28),
            Forward(len * 0.55, w * 0.75),
            Leaf(len * 0.48, 2),
          ]),
        )
      }
    }
  }
}

fn rewrite_fern(node : LNode) -> LNode {
  match node {
    Forward(len, w) => Forward(len, w)
    Turn(a) => Turn(a)
    Branch(inner) => Branch(rewrite_fern(inner))
    Leaf(s, tint) => Leaf(s, tint)
    Seq(items) => Seq(items.map(rewrite_fern))
    Apex(kind, len) => {
      let w = len * 0.1
      if kind == 0 {
        Seq(
          @list.List([
            Forward(len * 0.6, w),
            Branch(
              Seq(
                @list.List([
                  Turn(0.45),
                  Apex(1, len * 0.62),
                ]),
              ),
            ),
            Forward(len * 0.5, w * 0.9),
            Branch(
              Seq(
                @list.List([
                  Turn(-0.45),
                  Apex(1, len * 0.62),
                ]),
              ),
            ),
            Turn(0.06),
            Apex(0, len * 0.78),
          ]),
        )
      } else {
        Seq(
          @list.List([
            Forward(len * 0.7, w),
            Leaf(len * 0.4, 4),
            Turn(0.22),
            Forward(len * 0.45, w * 0.7),
            Leaf(len * 0.35, 5),
          ]),
        )
      }
    }
  }
}

fn eval_turtle(node : LNode, pose : Pose) -> (Pose, SvgScene) {
  match node {
    Forward(len, w) => {
      let nx = pose.x + len * @math.cos(pose.angle)
      let ny = pose.y + len * @math.sin(pose.angle)
      let next_pose = { x: nx, y: ny, angle: pose.angle, depth: pose.depth }
      let stroke = { x0: pose.x, y0: pose.y, x1: nx, y1: ny, width: w, kind: 0 }
      (next_pose, StrokeNode(stroke))
    }
    Turn(delta) => {
      let next_pose = {
        x: pose.x,
        y: pose.y,
        angle: pose.angle + delta,
        depth: pose.depth,
      }
      (next_pose, GroupNode(pose.depth, @list.List([])))
    }
    Leaf(scale, tint) => {
      let tip_x = pose.x + scale * @math.cos(pose.angle)
      let tip_y = pose.y + scale * @math.sin(pose.angle)
      let stroke = {
        x0: pose.x,
        y0: pose.y,
        x1: tip_x,
        y1: tip_y,
        width: scale * 0.45,
        kind: tint,
      }
      (pose, StrokeNode(stroke))
    }
    Apex(_, len) => {
      let nx = pose.x + len * 0.25 * @math.cos(pose.angle)
      let ny = pose.y + len * 0.25 * @math.sin(pose.angle)
      let stroke = {
        x0: pose.x,
        y0: pose.y,
        x1: nx,
        y1: ny,
        width: 0.4,
        kind: 9,
      }
      (pose, StrokeNode(stroke))
    }
    Branch(inner) => {
      let child_pose = {
        x: pose.x,
        y: pose.y,
        angle: pose.angle,
        depth: pose.depth + 1,
      }
      let (_, child_scene) = eval_turtle(inner, child_pose)
      // Restore parent pose functionally (persistent state!)
      (pose, child_scene)
    }
    Seq(items) => {
      let mut cur = pose
      let acc : Array[SvgScene] = []
      items.each(fn(item) {
        let (np, sc) = eval_turtle(item, cur)
        cur = np
        acc.push(sc)
      })
      (cur, GroupNode(pose.depth, @list.from_iter(acc.iter())))
    }
  }
}

fn write_quant_f64(buf : @buffer.Buffer, v : Double) -> Unit {
  let q = (v * 100.0 + (if v >= 0.0 { 0.5 } else { -0.5 })).to_int()
  let neg = q < 0
  let abs_q = if neg { -q } else { q }
  let whole = abs_q / 100
  let frac = abs_q % 100
  if neg {
    buf.write_byte(b'-')
  }
  buf.write_string_utf8(whole.to_string())
  buf.write_byte(b'.')
  if frac < 10 {
    buf.write_byte(b'0')
  }
  buf.write_string_utf8(frac.to_string())
}

fn emit_svg_scene(
  scene : SvgScene,
  buf : @buffer.Buffer,
  stats : RenderStats,
) -> Unit {
  match scene {
    StrokeNode(s) => {
      stats.include_pt(s.x0, s.y0)
      stats.include_pt(s.x1, s.y1)
      let dx = s.x1 - s.x0
      let dy = s.y1 - s.y0
      stats.total_len = stats.total_len + (dx * dx + dy * dy).sqrt()
      stats.stroke_count = stats.stroke_count + 1
      if s.kind > 0 && s.kind < 9 {
        stats.leaf_count = stats.leaf_count + 1
      }
      buf.write_string_utf8("<path d=\"M")
      write_quant_f64(buf, s.x0)
      buf.write_byte(b' ')
      write_quant_f64(buf, s.y0)
      buf.write_string_utf8(" L")
      write_quant_f64(buf, s.x1)
      buf.write_byte(b' ')
      write_quant_f64(buf, s.y1)
      buf.write_string_utf8("\" stroke-width=\"")
      write_quant_f64(buf, s.width)
      buf.write_string_utf8("\" data-k=\"")
      buf.write_string_utf8(s.kind.to_string())
      buf.write_string_utf8("\"/>")
    }
    GroupNode(depth, children) => {
      if depth < 0 {
        return
      }
      children.each(fn(ch) { emit_svg_scene(ch, buf, stats) })
    }
  }
}

fn fnv1a_bytes(h_in : UInt64, data : Bytes) -> UInt64 {
  let mut h = h_in
  for i = 0; i < data.length(); i = i + 1 {
    h = h ^ data[i].to_uint64()
    h = h * 1099511628211UL
  }
  h
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn verify_kat() -> Bool {
  let start = Apex(0, 10.0)
  let gen1 = rewrite_botanical(start, 42)
  let pose = { x: 0.0, y: 0.0, angle: -1.5707963267948966, depth: 0 }
  let (_, scene) = eval_turtle(gen1, pose)
  let buf = @buffer.Buffer()
  let stats = RenderStats::new()
  emit_svg_scene(scene, buf, stats)
  stats.stroke_count == 6 && stats.leaf_count == 2
}

pub fn benchmark() -> UInt64 {
  if !verify_kat() {
    return 0UL
  }

  let mut h = 14695981039346656037UL

  // Specimen 1: 5-generation botanical tree
  let mut tree = Apex(0, 22.0)
  for gen = 0; gen < 5; gen = gen + 1 {
    tree = rewrite_botanical(tree, 100 + gen * 37)
  }
  let (_, tree_scene) = eval_turtle(
    tree,
    { x: 256.0, y: 500.0, angle: -1.5707963267948966, depth: 0 },
  )
  let svg_buf = @buffer.Buffer()
  svg_buf.write_string_utf8("<svg viewBox=\"0 0 512 512\">")
  let tree_stats = RenderStats::new()
  emit_svg_scene(tree_scene, svg_buf, tree_stats)

  // Specimen 2: 5-generation fern frond
  let mut fern = Apex(0, 18.0)
  for gen = 0; gen < 5; gen = gen + 1 {
    fern = rewrite_fern(fern)
  }
  let (_, fern_scene) = eval_turtle(
    fern,
    { x: 120.0, y: 480.0, angle: -1.35, depth: 0 },
  )
  let fern_stats = RenderStats::new()
  emit_svg_scene(fern_scene, svg_buf, fern_stats)
  svg_buf.write_string_utf8("</svg>")

  let svg_bytes = svg_buf.to_bytes()
  h = fnv1a_bytes(h, svg_bytes)
  h = fnv1a_u64(h, svg_bytes.length().to_uint64())
  h = fnv1a_u64(h, tree_stats.stroke_count.to_uint64())
  h = fnv1a_u64(h, tree_stats.leaf_count.to_uint64())
  h = fnv1a_u64(h, fern_stats.stroke_count.to_uint64())
  h = fnv1a_u64(h, (tree_stats.total_len * 100.0).to_int64().reinterpret_as_uint64())
  h
}
