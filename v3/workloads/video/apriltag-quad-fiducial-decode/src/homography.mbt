// 4-Point DLT 3x3 Homography Solver & Bilinear Sub-Pixel Tag Grid Sampler

pub struct Homography {
  h : Array[Double] // 3x3 row-major, h[8] = 1.0
}

pub fn solve_homography(corners : Array[Pt2d]) -> (Bool, Homography) {
  // Canonical outer tag border corners in [-1, 1]^2
  let src : Array[(Double, Double)] = [
    (-1.0, -1.0),
    (1.0, -1.0),
    (1.0, 1.0),
    (-1.0, 1.0),
  ]

  // 8x8 linear system A * h = b for h00..h21 (h22 = 1)
  let a = Array::make(64, 0.0)
  let b = Array::make(8, 0.0)

  for i = 0; i < 4; i = i + 1 {
    let (x, y) = src[i]
    let u = corners[i].x
    let v = corners[i].y
    let r0 = 2 * i
    let r1 = r0 + 1

    a[r0 * 8 + 0] = x
    a[r0 * 8 + 1] = y
    a[r0 * 8 + 2] = 1.0
    a[r0 * 8 + 6] = -u * x
    a[r0 * 8 + 7] = -u * y
    b[r0] = u

    a[r1 * 8 + 3] = x
    a[r1 * 8 + 4] = y
    a[r1 * 8 + 5] = 1.0
    a[r1 * 8 + 6] = -v * x
    a[r1 * 8 + 7] = -v * y
    b[r1] = v
  }

  for col = 0; col < 8; col = col + 1 {
    let mut piv = col
    let mut best = a[col * 8 + col].abs()
    for r = col + 1; r < 8; r = r + 1 {
      let val = a[r * 8 + col].abs()
      if val > best {
        best = val
        piv = r
      }
    }
    if best < 1.0e-12 {
      return (false, { h: Array::make(9, 0.0) })
    }
    if piv != col {
      for c = col; c < 8; c = c + 1 {
        let tmp = a[col * 8 + c]
        a[col * 8 + c] = a[piv * 8 + c]
        a[piv * 8 + c] = tmp
      }
      let tb = b[col]
      b[col] = b[piv]
      b[piv] = tb
    }
    let diag = a[col * 8 + col]
    for r = col + 1; r < 8; r = r + 1 {
      let fac = a[r * 8 + col] / diag
      if fac == 0.0 { continue }
      a[r * 8 + col] = 0.0
      for c = col + 1; c < 8; c = c + 1 {
        a[r * 8 + c] = a[r * 8 + c] - fac * a[col * 8 + c]
      }
      b[r] = b[r] - fac * b[col]
    }
  }

  let sol = Array::make(9, 1.0)
  let mut i = 7
  while i >= 0 {
    let mut s = b[i]
    for c = i + 1; c < 8; c = c + 1 {
      s = s - a[i * 8 + c] * sol[c]
    }
    sol[i] = s / a[i * 8 + i]
    i = i - 1
  }
  (true, { h: sol })
}

pub fn Homography::project(self : Homography, tx : Double, ty : Double) -> (Double, Double) {
  let h = self.h
  let denom = h[6] * tx + h[7] * ty + h[8]
  let u = (h[0] * tx + h[1] * ty + h[2]) / denom
  let v = (h[3] * tx + h[4] * ty + h[5]) / denom
  (u, v)
}

pub fn sample_bilinear(frame : GrayFrame, u : Double, v : Double) -> Double {
  let x0 = u.floor().to_int()
  let y0 = v.floor().to_int()
  let fx = u - x0.to_double()
  let fy = v - y0.to_double()
  let v00 = frame.get(x0, y0).to_double()
  let v10 = frame.get(x0 + 1, y0).to_double()
  let v01 = frame.get(x0, y0 + 1).to_double()
  let v11 = frame.get(x0 + 1, y0 + 1).to_double()
  let top = v00 + fx * (v10 - v00)
  let bot = v01 + fx * (v11 - v01)
  top + fy * (bot - top)
}

pub struct DecodedTag {
  id : Int
  rotation : Int
  hamming : Int
  margin : Double
  quad : Quad2d
  hom : Homography
}

pub fn sample_and_decode_quad(
  frame : GrayFrame,
  quad : Quad2d,
  dict : Array[TagCode]
) -> (Bool, DecodedTag) {
  let empty_dec : DecodedTag = {
    id: -1,
    rotation: 0,
    hamming: 99,
    margin: 0.0,
    quad,
    hom: { h: Array::make(9, 0.0) },
  }
  let (ok, hom) = solve_homography(quad.corners)
  if !ok {
    return (false, empty_dec)
  }

  // Tag geometry: 8x8 inner grid (1-cell black border + 6x6 data payload)
  // Outer border of black square spans [-1, 1]^2 -> cell width = 2.0 / 8.0 = 0.25
  // Sample black border cells and white outer quiet-zone cells to build gray model
  let mut black_sum = 0.0
  let mut black_cnt = 0
  let mut white_sum = 0.0
  let mut white_cnt = 0

  for cell = 0; cell < 8; cell = cell + 1 {
    let c = -1.0 + (cell.to_double() + 0.5) * 0.25
    // Black border ring (inside [-1, 1])
    let bpts : Array[(Double, Double)] = [
      (c, -0.875), (c, 0.875), (-0.875, c), (0.875, c),
    ]
    for p = 0; p < 4; p = p + 1 {
      let (u, v) = hom.project(bpts[p].0, bpts[p].1)
      black_sum = black_sum + sample_bilinear(frame, u, v)
      black_cnt = black_cnt + 1
    }
    // White quiet zone ring (outside [-1, 1] at +-1.125)
    let wpts : Array[(Double, Double)] = [
      (c, -1.125), (c, 1.125), (-1.125, c), (1.125, c),
    ]
    for p = 0; p < 4; p = p + 1 {
      let (u, v) = hom.project(wpts[p].0, wpts[p].1)
      white_sum = white_sum + sample_bilinear(frame, u, v)
      white_cnt = white_cnt + 1
    }
  }

  let black_mean = black_sum / black_cnt.to_double()
  let white_mean = white_sum / white_cnt.to_double()
  if white_mean - black_mean < 35.0 {
    return (false, empty_dec)
  }
  let thresh = 0.5 * (black_mean + white_mean)

  let mut bits = 0UL
  let mut min_margin = 255.0
  for r = 0; r < 6; r = r + 1 {
    let ty = -0.75 + (r.to_double() + 0.5) * 0.25
    for c = 0; c < 6; c = c + 1 {
      let tx = -0.75 + (c.to_double() + 0.5) * 0.25
      let (u, v) = hom.project(tx, ty)
      let intensity = sample_bilinear(frame, u, v)
      let d = (intensity - thresh).abs()
      if d < min_margin {
        min_margin = d
      }
      if intensity > thresh {
        bits = bits | (1UL << (r * 6 + c))
      }
    }
  }

  let (tid, rot, hdist) = decode_tag_payload(dict, bits, 2)
  if tid < 0 {
    return (false, empty_dec)
  }
  (true, { id: tid, rotation: rot, hamming: hdist, margin: min_margin, quad, hom })
}
