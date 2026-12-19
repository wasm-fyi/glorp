pub struct RgbImage {
  w : Int
  h : Int
  r : FixedArray[Int]
  g : FixedArray[Int]
  b : FixedArray[Int]
  sat_r : FixedArray[Int64]
  sat_g : FixedArray[Int64]
  sat_b : FixedArray[Int64]
  sat_sq : FixedArray[Int64]
}

fn clamp_u8(v : Int) -> Int {
  if v < 0 {
    0
  } else if v > 255 {
    255
  } else {
    v
  }
}

pub fn RgbImage::synth(w : Int, h : Int, seed : UInt64) -> RgbImage {
  let n = w * h
  let r = FixedArray::make(n, 0)
  let g = FixedArray::make(n, 0)
  let b = FixedArray::make(n, 0)
  let stride = w + 1
  let sat_n = (w + 1) * (h + 1)
  let sat_r = FixedArray::make(sat_n, 0L)
  let sat_g = FixedArray::make(sat_n, 0L)
  let sat_b = FixedArray::make(sat_n, 0L)
  let sat_sq = FixedArray::make(sat_n, 0L)

  let mut rng = seed
  for y = 0; y < h; y = y + 1 {
    for x = 0; x < w; x = x + 1 {
      rng = rng * 6364136223846793005UL + 1442695040888963407UL
      let noise = ((rng >> 56).to_int() & 7) - 3

      // Sky-to-horizon smooth gradient
      let mut cr = 36 + (y * 140) / h
      let mut cg = 72 + (y * 90) / h
      let mut cb = 165 - (y * 70) / h

      // Disk object 1 (warm sun/circle)
      let dx1 = x - 38
      let dy1 = y - 34
      if dx1 * dx1 + dy1 * dy1 < 22 * 22 {
        cr = 232 - (dx1 + 22)
        cg = 178 - (dy1 + 22)
        cb = 68
      }

      // Rotated building/polygon region
      if x >= 68 && x < 114 && y >= 22 && y < 78 {
        let diag = (x - 68) + (y - 22)
        if diag < 68 {
          cr = 86 + (x - 68) / 2
          cg = 148 + (y - 22) / 3
          cb = 122
        } else {
          cr = 188
          cg = 82
          cb = 96
        }
      }

      // Textured lower band (checker-wave field)
      if y >= 86 {
        let wave = ((x * 3 + y * 5) / 16) % 2
        if wave == 0 {
          cr = 54 + (x % 24)
          cg = 128 + ((y - 86) * 2)
          cb = 62
        } else {
          cr = 74 + (x % 18)
          cg = 152 + ((y - 86) * 2)
          cb = 78
        }
      }

      // Inner dark ring
      let dx2 = x - 44
      let dy2 = y - 88
      let d2 = dx2 * dx2 + dy2 * dy2
      if d2 >= 10 * 10 && d2 <= 18 * 18 {
        cr = 42
        cg = 48
        cb = 64
      }

      let idx = y * w + x
      let pr = clamp_u8(cr + noise)
      let pg = clamp_u8(cg + noise)
      let pb = clamp_u8(cb + noise)
      r[idx] = pr
      g[idx] = pg
      b[idx] = pb

      let sq = pr.to_int64() * pr.to_int64() +
        pg.to_int64() * pg.to_int64() +
        pb.to_int64() * pb.to_int64()
      let si = (y + 1) * stride + (x + 1)
      let s_up = y * stride + (x + 1)
      let s_left = (y + 1) * stride + x
      let s_ul = y * stride + x
      sat_r[si] = pr.to_int64() + sat_r[s_up] + sat_r[s_left] - sat_r[s_ul]
      sat_g[si] = pg.to_int64() + sat_g[s_up] + sat_g[s_left] - sat_g[s_ul]
      sat_b[si] = pb.to_int64() + sat_b[s_up] + sat_b[s_left] - sat_b[s_ul]
      sat_sq[si] = sq + sat_sq[s_up] + sat_sq[s_left] - sat_sq[s_ul]
    }
  }
  { w, h, r, g, b, sat_r, sat_g, sat_b, sat_sq }
}

pub fn RgbImage::box_stats(
  self : RgbImage,
  x : Int,
  y : Int,
  bw : Int,
  bh : Int,
) -> (Int64, Int64, Int64, Int64, Int64) {
  let stride = self.w + 1
  let x1 = x
  let y1 = y
  let x2 = x + bw
  let y2 = y + bh
  let br = y2 * stride + x2
  let tr = y1 * stride + x2
  let bl = y2 * stride + x1
  let tl = y1 * stride + x1

  let sr = self.sat_r[br] - self.sat_r[tr] - self.sat_r[bl] + self.sat_r[tl]
  let sg = self.sat_g[br] - self.sat_g[tr] - self.sat_g[bl] + self.sat_g[tl]
  let sb = self.sat_b[br] - self.sat_b[tr] - self.sat_b[bl] + self.sat_b[tl]
  let ssq = self.sat_sq[br] - self.sat_sq[tr] - self.sat_sq[bl] + self.sat_sq[tl]
  let area = (bw * bh).to_int64()
  // Channel-summed variance * area = area * sum_sq - (sr^2 + sg^2 + sb^2)
  let num = area * ssq - (sr * sr + sg * sg + sb * sb)
  let variance = if area > 0L { num / (area * area) } else { 0L }
  (sr, sg, sb, ssq, variance)
}
