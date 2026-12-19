priv struct Rect {
  x0 : Double
  y0 : Double
  x1 : Double
  y1 : Double
}

fn Rect::empty() -> Rect {
  { x0: 0.0, y0: 0.0, x1: 0.0, y1: 0.0 }
}

fn Rect::is_empty(self : Rect) -> Bool {
  self.x1 <= self.x0 || self.y1 <= self.y0
}

fn Rect::area(self : Rect) -> Double {
  if self.is_empty() {
    0.0
  } else {
    (self.x1 - self.x0) * (self.y1 - self.y0)
  }
}

fn Rect::union(self : Rect, other : Rect) -> Rect {
  if self.is_empty() {
    return other
  }
  if other.is_empty() {
    return self
  }
  {
    x0: if self.x0 < other.x0 { self.x0 } else { other.x0 },
    y0: if self.y0 < other.y0 { self.y0 } else { other.y0 },
    x1: if self.x1 > other.x1 { self.x1 } else { other.x1 },
    y1: if self.y1 > other.y1 { self.y1 } else { other.y1 },
  }
}

fn Rect::intersect(self : Rect, other : Rect) -> Rect {
  let x0 = if self.x0 > other.x0 { self.x0 } else { other.x0 }
  let y0 = if self.y0 > other.y0 { self.y0 } else { other.y0 }
  let x1 = if self.x1 < other.x1 { self.x1 } else { other.x1 }
  let y1 = if self.y1 < other.y1 { self.y1 } else { other.y1 }
  if x1 <= x0 || y1 <= y0 {
    Rect::empty()
  } else {
    { x0, y0, x1, y1 }
  }
}

fn Rect::overlaps(self : Rect, other : Rect) -> Bool {
  !self.intersect(other).is_empty()
}

fn Rect::enlargement(self : Rect, other : Rect) -> Double {
  self.union(other).area() - self.area()
}

priv struct Affine2D {
  m00 : Double
  m01 : Double
  m10 : Double
  m11 : Double
  tx : Double
  ty : Double
}

fn Affine2D::identity() -> Affine2D {
  { m00: 1.0, m01: 0.0, m10: 0.0, m11: 1.0, tx: 0.0, ty: 0.0 }
}

fn Affine2D::translate(dx : Double, dy : Double) -> Affine2D {
  { m00: 1.0, m01: 0.0, m10: 0.0, m11: 1.0, tx: dx, ty: dy }
}

fn Affine2D::rotate(rad : Double) -> Affine2D {
  let c = @math.cos(rad)
  let s = @math.sin(rad)
  { m00: c, m01: -s, m10: s, m11: c, tx: 0.0, ty: 0.0 }
}

fn Affine2D::mul(self : Affine2D, o : Affine2D) -> Affine2D {
  {
    m00: self.m00 * o.m00 + self.m01 * o.m10,
    m01: self.m00 * o.m01 + self.m01 * o.m11,
    m10: self.m10 * o.m00 + self.m11 * o.m10,
    m11: self.m10 * o.m01 + self.m11 * o.m11,
    tx: self.m00 * o.tx + self.m01 * o.ty + self.tx,
    ty: self.m10 * o.tx + self.m11 * o.ty + self.ty,
  }
}

fn Affine2D::apply(self : Affine2D, x : Double, y : Double) -> (Double, Double) {
  (self.m00 * x + self.m01 * y + self.tx, self.m10 * x + self.m11 * y + self.ty)
}

fn Affine2D::transform_rect(self : Affine2D, r : Rect) -> Rect {
  let (x0, y0) = self.apply(r.x0, r.y0)
  let (x1, y1) = self.apply(r.x1, r.y0)
  let (x2, y2) = self.apply(r.x1, r.y1)
  let (x3, y3) = self.apply(r.x0, r.y1)
  let mut min_x = x0
  let mut min_y = y0
  let mut max_x = x0
  let mut max_y = y0
  for p in [(x1, y1), (x2, y2), (x3, y3)] {
    if p.0 < min_x {
      min_x = p.0
    }
    if p.1 < min_y {
      min_y = p.1
    }
    if p.0 > max_x {
      max_x = p.0
    }
    if p.1 > max_y {
      max_y = p.1
    }
  }
  { x0: min_x, y0: min_y, x1: max_x, y1: max_y }
}

priv struct Color {
  r : Int
  g : Int
  b : Int
  a : Int
}

priv enum BlendMode {
  SrcOver
  Multiply
  Screen
  Overlay
}

priv enum VectorShape {
  FillRect(Rect)
  RoundedRect(Rect, Double)
  QuadRibbon(Double, Double, Double, Double, Double, Double, Double) // x0,y0,cx,cy,x1,y1,stroke_w
  Disc(Double, Double, Double) // cx, cy, radius
}

fn VectorShape::local_bounds(self : VectorShape) -> Rect {
  match self {
    FillRect(r) => r
    RoundedRect(r, _) => r
    QuadRibbon(x0, y0, cx, cy, x1, y1, sw) => {
      let pad = sw * 0.5 + 1.5
      let min_x = [x0, cx, x1].fold(init=x0, fn(a, b) { if a < b { a } else { b } })
      let min_y = [y0, cy, y1].fold(init=y0, fn(a, b) { if a < b { a } else { b } })
      let max_x = [x0, cx, x1].fold(init=x0, fn(a, b) { if a > b { a } else { b } })
      let max_y = [y0, cy, y1].fold(init=y0, fn(a, b) { if a > b { a } else { b } })
      { x0: min_x - pad, y0: min_y - pad, x1: max_x + pad, y1: max_y + pad }
    }
    Disc(cx, cy, r) => { x0: cx - r - 1.0, y0: cy - r - 1.0, x1: cx + r + 1.0, y1: cy + r + 1.0 }
  }
}

fn hash_u64(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 31)
}

fn quant_f64(v : Double) -> UInt64 {
  (v * 1000.0 + (if v >= 0.0 { 0.5 } else { -0.5 })).to_int64().reinterpret_as_uint64()
}
