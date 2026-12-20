// ============================================================================
// OpenType COLRv1 Data Model: Affine2x3, Paint DAG, Gradients, Glyphs, ClipBox
// ============================================================================

priv struct Rgba {
  r : Double
  g : Double
  b : Double
  a : Double
}

fn Rgba::zero() -> Rgba {
  { r: 0.0, g: 0.0, b: 0.0, a: 0.0 }
}

fn Rgba::from_bytes(r : Int, g : Int, b : Int, a : Int) -> Rgba {
  let af = a.to_double() / 255.0
  {
    r: (r.to_double() / 255.0) * af,
    g: (g.to_double() / 255.0) * af,
    b: (b.to_double() / 255.0) * af,
    a: af,
  }
}

priv struct Affine2x3 {
  xx : Double
  yx : Double
  xy : Double
  yy : Double
  dx : Double
  dy : Double
}

fn Affine2x3::identity() -> Affine2x3 {
  { xx: 1.0, yx: 0.0, xy: 0.0, yy: 1.0, dx: 0.0, dy: 0.0 }
}

fn Affine2x3::mul(self : Affine2x3, o : Affine2x3) -> Affine2x3 {
  {
    xx: self.xx * o.xx + self.xy * o.yx,
    yx: self.yx * o.xx + self.yy * o.yx,
    xy: self.xx * o.xy + self.xy * o.yy,
    yy: self.yx * o.xy + self.yy * o.yy,
    dx: self.xx * o.dx + self.xy * o.dy + self.dx,
    dy: self.yx * o.dx + self.yy * o.dy + self.dy,
  }
}

fn Affine2x3::invert(self : Affine2x3) -> Affine2x3? {
  let det = self.xx * self.yy - self.xy * self.yx
  if det.abs() < 1.0e-12 {
    None
  } else {
    let inv_det = 1.0 / det
    let xx = self.yy * inv_det
    let yx = -self.yx * inv_det
    let xy = -self.xy * inv_det
    let yy = self.xx * inv_det
    let dx = -(xx * self.dx + xy * self.dy)
    let dy = -(yx * self.dx + yy * self.dy)
    Some({ xx, yx, xy, yy, dx, dy })
  }
}

fn Affine2x3::apply(self : Affine2x3, x : Double, y : Double) -> (Double, Double) {
  (self.xx * x + self.xy * y + self.dx, self.yx * x + self.yy * y + self.dy)
}

fn Affine2x3::translate(tx : Double, ty : Double) -> Affine2x3 {
  { xx: 1.0, yx: 0.0, xy: 0.0, yy: 1.0, dx: tx, dy: ty }
}

fn Affine2x3::scale_around(
  sx : Double,
  sy : Double,
  cx : Double,
  cy : Double,
) -> Affine2x3 {
  {
    xx: sx,
    yx: 0.0,
    xy: 0.0,
    yy: sy,
    dx: cx - sx * cx,
    dy: cy - sy * cy,
  }
}

fn Affine2x3::rotate_around(
  angle_rad : Double,
  cx : Double,
  cy : Double,
) -> Affine2x3 {
  let c = @math.cos(angle_rad)
  let s = @math.sin(angle_rad)
  {
    xx: c,
    yx: s,
    xy: -s,
    yy: c,
    dx: cx - c * cx + s * cy,
    dy: cy - s * cx - c * cy,
  }
}

fn Affine2x3::skew_around(
  kx_rad : Double,
  ky_rad : Double,
  cx : Double,
  cy : Double,
) -> Affine2x3 {
  let tx = @math.tan(kx_rad)
  let ty = @math.tan(ky_rad)
  {
    xx: 1.0,
    yx: ty,
    xy: -tx,
    yy: 1.0,
    dx: tx * cy,
    dy: -ty * cx,
  }
}

priv enum ExtendMode {
  Pad
  Repeat
  Reflect
}

priv struct ColorStop {
  offset : Double
  palette_index : Int
  alpha : Double
}

priv enum CompositeMode {
  Clear
  Src
  Dest
  SrcOver
  DestOver
  SrcIn
  DestIn
  SrcOut
  DestOut
  SrcAtop
  DestAtop
  Xor
  Plus
  Screen
  Overlay
  Darken
  Lighten
  ColorDodge
  ColorBurn
  HardLight
  SoftLight
  Difference
  Exclusion
  Multiply
  HslHue
  HslSaturation
  HslColor
  HslLuminosity
}

priv enum Paint {
  PaintColrLayers(Array[Int])
  PaintSolid(Int, Double)
  PaintLinearGradient(
    Double,
    Double,
    Double,
    Double,
    Double,
    Double,
    Array[ColorStop],
    ExtendMode,
  )
  PaintRadialGradient(
    Double,
    Double,
    Double,
    Double,
    Double,
    Double,
    Array[ColorStop],
    ExtendMode,
  )
  PaintSweepGradient(
    Double,
    Double,
    Double,
    Double,
    Array[ColorStop],
    ExtendMode,
  )
  PaintGlyph(Int, Int)
  PaintColrGlyph(Int)
  PaintTransform(Affine2x3, Int)
  PaintTranslate(Double, Double, Int)
  PaintScale(Double, Double, Double, Double, Int)
  PaintRotate(Double, Double, Double, Int)
  PaintSkew(Double, Double, Double, Double, Int)
  PaintComposite(Int, CompositeMode, Int)
}

priv struct ClipBox {
  xmin : Double
  ymin : Double
  xmax : Double
  ymax : Double
}

priv enum PathCmd {
  MoveTo(Double, Double)
  LineTo(Double, Double)
  QuadTo(Double, Double, Double, Double)
  CubicTo(Double, Double, Double, Double, Double, Double)
  Close
}

priv struct FlatEdge {
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
  dir : Int
}

priv struct GlyphOutline {
  edges : Array[FlatEdge]
}

priv struct ColrFont {
  palettes : Array[Array[Rgba]]
  foreground : Rgba
  glyphs : Array[GlyphOutline]
  paints : Array[Paint]
  base_glyphs : @hashmap.HashMap[Int, Int]
  clip_boxes : @hashmap.HashMap[Int, ClipBox]
}

priv suberror PaintEvalError {
  CycleDetected(Int)
  DepthExceeded(Int)
  InvalidPaintNode(Int)
  InvalidGlyph(Int)
}

fn clamp01(v : Double) -> Double {
  if v < 0.0 {
    0.0
  } else if v > 1.0 {
    1.0
  } else {
    v
  }
}

fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}
