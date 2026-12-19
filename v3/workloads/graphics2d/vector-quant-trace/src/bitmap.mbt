// Bilevel Bitmap Corpus & Potrace XOR-Boundary Contour Decomposition

pub struct Bitmap {
  w : Int
  h : Int
  px : Array[Int]
}

pub struct Pt2i {
  x : Int
  y : Int
}

pub struct RawPath {
  sign : Int // +1 outer, -1 hole
  area : Int
  pts : Array[Pt2i]
}

pub fn Bitmap::new(w : Int, h : Int) -> Bitmap {
  { w, h, px: Array::make(w * h, 0) }
}

pub fn Bitmap::clone(self : Bitmap) -> Bitmap {
  let out = Array::make(self.px.length(), 0)
  for i = 0; i < self.px.length(); i = i + 1 {
    out[i] = self.px[i]
  }
  { w: self.w, h: self.h, px: out }
}

fn Bitmap::get(self : Bitmap, x : Int, y : Int) -> Int {
  if x < 0 || x >= self.w || y < 0 || y >= self.h {
    0
  } else {
    self.px[y * self.w + x]
  }
}

fn Bitmap::set(self : Bitmap, x : Int, y : Int, v : Int) -> Unit {
  if x >= 0 && x < self.w && y >= 0 && y < self.h {
    self.px[y * self.w + x] = v
  }
}

pub fn Bitmap::total_black_area(self : Bitmap) -> Int {
  let mut s = 0
  for i = 0; i < self.px.length(); i = i + 1 {
    s = s + self.px[i]
  }
  s
}

// Compute 2x2 neighborhood majority around corner (x, y) for minority turn policy
fn majority(bm : Bitmap, x : Int, y : Int) -> Int {
  let mut m = 0
  for i = 2; i < 5; i = i + 1 {
    let mut ct = 0
    for a = -i + 1; a <= i - 1; a = a + 1 {
      ct = ct + (if bm.get(x + a, y + i - 1) != 0 { 1 } else { -1 })
      ct = ct + (if bm.get(x + i - 1, y + a - 1) != 0 { 1 } else { -1 })
      ct = ct + (if bm.get(x + a - 1, y - i) != 0 { 1 } else { -1 })
      ct = ct + (if bm.get(x - i, y + a) != 0 { 1 } else { -1 })
    }
    if ct > 0 {
      m = 1
      break
    } else if ct < 0 {
      m = 0
      break
    }
  }
  m
}

// Clear interior of a closed axis-aligned grid path via scanline XOR inversion
fn xor_path(bm : Bitmap, pts : Array[Pt2i]) -> Unit {
  let n = pts.length()
  if n == 0 {
    return
  }
  let mut min_y = pts[0].y
  let mut max_y = pts[0].y
  for i = 1; i < n; i = i + 1 {
    if pts[i].y < min_y {
      min_y = pts[i].y
    }
    if pts[i].y > max_y {
      max_y = pts[i].y
    }
  }
  let mut z_y = pts[n - 1].y
  for i = 0; i < n; i = i + 1 {
    let y = pts[i].y
    if y != z_y {
      let y_row = if y < z_y { y } else { z_y }
      let x = pts[i].x
      for xx = x; xx < bm.w; xx = xx + 1 {
        let cur = bm.get(xx, y_row)
        bm.set(xx, y_row, 1 - cur)
      }
    }
    z_y = y
  }
  let _ = min_y
  let _ = max_y
}

fn find_path(bm : Bitmap, orig : Bitmap, x0 : Int, y0 : Int, sign : Int) -> RawPath {
  let pts : Array[Pt2i] = []
  let mut x = x0
  let mut y = y0
  let mut dir_x = 0
  let mut dir_y = 1
  if sign < 0 {
    // Inner boundary still starts going down with black on right
    dir_x = 0
    dir_y = 1
  }
  let mut area = 0

  while true {
    pts.push({ x, y })
    let nx = x + dir_x
    let ny = y + dir_y
    area = area + x * ny - y * nx
    x = nx
    y = ny
    if x == x0 && y == y0 {
      break
    }
    if pts.length() > bm.w * bm.h * 4 + 16 {
      break
    }
    // Left and right pixels ahead of corner (x, y) moving in (dir_x, dir_y)
    let c = bm.get(x + (dir_x + dir_y - 1) / 2, y + (dir_y - dir_x - 1) / 2)
    let d = bm.get(x + (dir_x - dir_y - 1) / 2, y + (dir_y + dir_x - 1) / 2)
    if d != 0 && c == 0 {
      // Ambiguous checkerboard vertex: apply Potrace minority turn policy
      let turn_right = majority(orig, x, y) != 0
      if turn_right {
        let tmp = dir_x
        dir_x = -dir_y
        dir_y = tmp
      } else {
        let tmp = dir_x
        dir_x = dir_y
        dir_y = -tmp
      }
    } else if d != 0 {
      // Right turn (screen coords +x right, +y down)
      let tmp = dir_x
      dir_x = -dir_y
      dir_y = tmp
    } else if c == 0 {
      // Left turn
      let tmp = dir_x
      dir_x = dir_y
      dir_y = -tmp
    }
  }
  let abs_area = if area < 0 { -area / 2 } else { area / 2 }
  { sign, area: abs_area, pts }
}

pub fn decompose_bitmap(src : Bitmap, turdsize : Int) -> Array[RawPath] {
  let bm = src.clone()
  let paths : Array[RawPath] = []
  for y = 0; y < bm.h; y = y + 1 {
    for x = 0; x < bm.w; x = x + 1 {
      if bm.get(x, y) != 0 {
        let sign = if src.get(x, y) != 0 { 1 } else { -1 }
        let p = find_path(bm, src, x, y, sign)
        xor_path(bm, p.pts)
        if p.area >= turdsize && p.pts.length() >= 4 {
          paths.push(p)
        }
      }
    }
  }
  paths
}

pub fn build_bitmap_corpus() -> Array[Bitmap] {
  let size = 128

  // 1. Mechanical gear with 12 involute-like teeth, center hub bore, and 4 lightening holes
  let gear = Bitmap::new(size, size)
  let cx = 64.0
  let cy = 64.0
  for y = 0; y < size; y = y + 1 {
    for x = 0; x < size; x = x + 1 {
      let dx = x.to_double() + 0.5 - cx
      let dy = y.to_double() + 0.5 - cy
      let r = (dx * dx + dy * dy).sqrt()
      let ang = @math.atan2(dy, dx)
      let tooth = @math.cos(ang * 12.0)
      let outer_r = 46.0 + (if tooth > 0.15 { 7.5 } else if tooth > -0.15 { tooth * 25.0 + 3.75 } else { 0.0 })
      let mut inside = r <= outer_r && r >= 13.0
      // Keyway notch in inner hub
      if r >= 10.0 && r <= 15.0 && dx > -4.0 && dx < 4.0 && dy < 0.0 {
        inside = false
      }
      // 4 circular lightening cutouts
      for k = 0; k < 4; k = k + 1 {
        let ka = k.to_double() * 1.5707963267948966 + 0.4
        let hx = 28.0 * @math.cos(ka)
        let hy = 28.0 * @math.sin(ka)
        let hdx = dx - hx
        let hdy = dy - hy
        if hdx * hdx + hdy * hdy <= 49.0 {
          inside = false
        }
      }
      if inside {
        gear.set(x, y, 1)
      }
    }
  }
  // Add small 2-pixel speckles to exercise turdsize filtering
  gear.set(4, 4, 1)
  gear.set(4, 5, 1)
  gear.set(120, 118, 1)

  // 2. Botanical rosette emblem with overlapping curved petals and hollow center ring
  let rosette = Bitmap::new(size, size)
  for y = 0; y < size; y = y + 1 {
    for x = 0; x < size; x = x + 1 {
      let dx = x.to_double() + 0.5 - cx
      let dy = y.to_double() + 0.5 - cy
      let r = (dx * dx + dy * dy).sqrt()
      let ang = @math.atan2(dy, dx)
      let wave = 34.0 + 18.0 * @math.cos(5.0 * ang) + 6.0 * @math.sin(10.0 * ang)
      let in_petal = r <= wave && r >= 16.0
      let in_core = r <= 9.0
      if in_petal || in_core {
        rosette.set(x, y, 1)
      }
    }
  }

  // 3. Geometric stencil glyph ('A'-like arch + diagonal crossbar + nested triangular aperture)
  let glyph = Bitmap::new(size, size)
  for y = 14; y < 114; y = y + 1 {
    let t = (y - 14).to_double() / 100.0
    let half_w = 8.0 + 38.0 * t
    let inner_w = -4.0 + 22.0 * t
    for x = 0; x < size; x = x + 1 {
      let dx = x.to_double() + 0.5 - cx
      let adx = if dx < 0.0 { -dx } else { dx }
      let in_outer = adx <= half_w
      let in_hole = y >= 32 && y <= 66 && adx <= inner_w
      let in_bar = y >= 72 && y <= 84 && adx <= half_w - 4.0
      let in_arch = y >= 88 && adx <= inner_w - 2.0
      if in_outer && !in_hole && !in_arch {
        glyph.set(x, y, 1)
      } else if in_bar {
        glyph.set(x, y, 1)
      }
    }
  }

  [gear, rosette, glyph]
}
