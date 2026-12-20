// ============================================================================
// Vector Glyph Outline Flattening, Non-Zero Winding Coverage & Tile Canvas
// ============================================================================

fn flatten_outline(cmds : Array[PathCmd]) -> Array[FlatEdge] {
  let edges : Array[FlatEdge] = []
  let mut cx = 0.0
  let mut cy = 0.0
  let mut sx = 0.0
  let mut sy = 0.0

  fn push_seg(x0 : Double, y0 : Double, x1 : Double, y1 : Double) -> Unit {
    if (y1 - y0).abs() > 1.0e-7 {
      if y0 < y1 {
        edges.push({ x0, y0, x1, y1, dir: 1 })
      } else {
        edges.push({ x0: x1, y0: y1, x1: x0, y1: y0, dir: -1 })
      }
    }
  }

  for i = 0; i < cmds.length(); i = i + 1 {
    match cmds[i] {
      MoveTo(x, y) => {
        cx = x
        cy = y
        sx = x
        sy = y
      }
      LineTo(x, y) => {
        push_seg(cx, cy, x, y)
        cx = x
        cy = y
      }
      QuadTo(x1, y1, x2, y2) => {
        let steps = 6
        let mut px = cx
        let mut py = cy
        for k = 1; k <= steps; k = k + 1 {
          let t = k.to_double() / steps.to_double()
          let it = 1.0 - t
          let nx = it * it * cx + 2.0 * it * t * x1 + t * t * x2
          let ny = it * it * cy + 2.0 * it * t * y1 + t * t * y2
          push_seg(px, py, nx, ny)
          px = nx
          py = ny
        }
        cx = x2
        cy = y2
      }
      CubicTo(x1, y1, x2, y2, x3, y3) => {
        let steps = 8
        let mut px = cx
        let mut py = cy
        for k = 1; k <= steps; k = k + 1 {
          let t = k.to_double() / steps.to_double()
          let it = 1.0 - t
          let it2 = it * it
          let t2 = t * t
          let nx = it2 * it * cx +
            3.0 * it2 * t * x1 +
            3.0 * it * t2 * x2 +
            t2 * t * x3
          let ny = it2 * it * cy +
            3.0 * it2 * t * y1 +
            3.0 * it * t2 * y2 +
            t2 * t * y3
          push_seg(px, py, nx, ny)
          px = nx
          py = ny
        }
        cx = x3
        cy = y3
      }
      Close => {
        if (cx - sx).abs() > 1.0e-7 || (cy - sy).abs() > 1.0e-7 {
          push_seg(cx, cy, sx, sy)
        }
        cx = sx
        cy = sy
      }
    }
  }
  edges
}

fn glyph_winding_hit(edges : Array[FlatEdge], px : Double, py : Double) -> Bool {
  let mut winding = 0
  for i = 0; i < edges.length(); i = i + 1 {
    let e = edges[i]
    if py >= e.y0 && py < e.y1 {
      let x_int = e.x0 + ((py - e.y0) * (e.x1 - e.x0)) / (e.y1 - e.y0)
      if x_int > px {
        winding = winding + e.dir
      }
    }
  }
  winding != 0
}

fn glyph_coverage_2x2(
  outline : GlyphOutline,
  inv_xf : Affine2x3,
  cx : Double,
  cy : Double,
  px_step : Double,
) -> Double {
  let q = px_step * 0.25
  let mut hits = 0
  let (x0, y0) = inv_xf.apply(cx - q, cy - q)
  if glyph_winding_hit(outline.edges, x0, y0) {
    hits = hits + 1
  }
  let (x1, y1) = inv_xf.apply(cx + q, cy - q)
  if glyph_winding_hit(outline.edges, x1, y1) {
    hits = hits + 1
  }
  let (x2, y2) = inv_xf.apply(cx - q, cy + q)
  if glyph_winding_hit(outline.edges, x2, y2) {
    hits = hits + 1
  }
  let (x3, y3) = inv_xf.apply(cx + q, cy + q)
  if glyph_winding_hit(outline.edges, x3, y3) {
    hits = hits + 1
  }
  hits.to_double() * 0.25
}

priv struct Canvas {
  width : Int
  height : Int
  pixels : Array[Rgba]
}

fn Canvas::new(width : Int, height : Int) -> Canvas {
  let pixels = Array::make(width * height, Rgba::zero())
  { width, height, pixels }
}

fn Canvas::clear(self : Canvas) -> Unit {
  for i = 0; i < self.pixels.length(); i = i + 1 {
    self.pixels[i] = Rgba::zero()
  }
}

fn Canvas::hash(self : Canvas, seed : UInt64) -> UInt64 {
  let mut h = seed
  for i = 0; i < self.pixels.length(); i = i + 1 {
    let p = self.pixels[i]
    let qr = (clamp01(p.r) * 255.0 + 0.5).to_int().to_uint64()
    let qg = (clamp01(p.g) * 255.0 + 0.5).to_int().to_uint64()
    let qb = (clamp01(p.b) * 255.0 + 0.5).to_int().to_uint64()
    let qa = (clamp01(p.a) * 255.0 + 0.5).to_int().to_uint64()
    let packed = (qr << 24) | (qg << 16) | (qb << 8) | qa
    h = fnv_mix(h, packed)
  }
  h
}
