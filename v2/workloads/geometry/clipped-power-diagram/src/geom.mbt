pub struct Point {
  x : Double
  y : Double
}

pub struct Site {
  mut x : Double
  mut y : Double
  w : Double
  id : Int
}

pub fn pt(x : Double, y : Double) -> Point {
  { x, y }
}

pub fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

pub fn rand_unit(rng : Ref[UInt64]) -> Double {
  rng.val = xorshift64(rng.val)
  let bits = (rng.val >> 11) & 0x1FFFFFFFFFFFFFUL
  bits.to_double() / 9007199254740992.0
}

pub fn make_domain_box(w : Double, h : Double) -> Array[Point] {
  [pt(0.0, 0.0), pt(w, 0.0), pt(w, h), pt(0.0, h)]
}

pub fn make_domain_octagon(r : Double) -> Array[Point] {
  let d = r * 0.7071067811865476
  [
    pt(r, 0.0),
    pt(d, d),
    pt(0.0, r),
    pt(-d, d),
    pt(-r, 0.0),
    pt(-d, -d),
    pt(0.0, -r),
    pt(d, -d),
  ]
}

pub fn generate_sites(
  n : Int,
  min_x : Double,
  max_x : Double,
  min_y : Double,
  max_y : Double,
  weight_scale : Double,
  seed : UInt64
) -> Array[Site] {
  let rng = Ref(seed ^ 0xA0761D6478BD642FUL)
  let sites : Array[Site] = Array(capacity=n)
  let dx = max_x - min_x
  let dy = max_y - min_y
  for i = 0; i < n; i = i + 1 {
    let x = min_x + rand_unit(rng) * dx
    let y = min_y + rand_unit(rng) * dy
    // Varied weights cause some sites to dominate large cells and others to shrink/disappear
    let w = (rand_unit(rng) - 0.35) * weight_scale
    sites.push({ x, y, w, id: i })
  }
  sites
}

pub fn polygon_area_and_centroid(poly : Array[Point]) -> (Double, Point) {
  let k = poly.length()
  if k < 3 {
    return (0.0, pt(0.0, 0.0))
  }
  let mut area2 = 0.0
  let mut cx = 0.0
  let mut cy = 0.0
  for i = 0; i < k; i = i + 1 {
    let a = poly[i]
    let b = poly[(i + 1) % k]
    let cross = a.x * b.y - b.x * a.y
    area2 = area2 + cross
    cx = cx + (a.x + b.x) * cross
    cy = cy + (a.y + b.y) * cross
  }
  let area = area2 * 0.5
  if area <= 1.0e-15 {
    return (0.0, pt(0.0, 0.0))
  }
  let inv = 1.0 / (3.0 * area2)
  (area, pt(cx * inv, cy * inv))
}
