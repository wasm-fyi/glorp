// Optimal Subpixel Vertex Adjustment & Smooth Cubic Bezier Synthesis

pub struct Vec2 {
  x : Double
  y : Double
}

pub enum CurveSeg {
  Corner(Vec2, Vec2)       // sharp corner vertex, end midpoint
  Bezier(Vec2, Vec2, Vec2) // c1, c2, end midpoint
}

pub struct TracedCurve {
  sign : Int
  start : Vec2
  segs : Array[CurveSeg]
  signed_area : Double
  arc_length : Double
}

fn pt_sub(a : Vec2, b : Vec2) -> Vec2 {
  { x: a.x - b.x, y: a.y - b.y }
}

fn pt_add(a : Vec2, b : Vec2) -> Vec2 {
  { x: a.x + b.x, y: a.y + b.y }
}

fn pt_lerp(a : Vec2, b : Vec2, t : Double) -> Vec2 {
  { x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t }
}

fn dpara2(a : Vec2, b : Vec2, c : Vec2) -> Double {
  (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
}

fn ddenom(a : Vec2, b : Vec2) -> Double {
  let rx = b.y - a.y
  let ry = -(b.x - a.x)
  let ax = if rx < 0.0 { -rx } else { rx }
  let ay = if ry < 0.0 { -ry } else { ry }
  ax + ay
}

// Construct 3x3 symmetric quadratic form Q for segment [i..j] and return 6 upper-tri coeffs (q00,q01,q02,q11,q12,q22)
fn pointslope_q(
  pts : Array[Pt2i],
  x0 : Int,
  y0 : Int,
  sums : Array[PathSums],
  i : Int,
  j_in : Int,
) -> (Vec2, Vec2, Array[Double]) {
  let n = pts.length()
  let mut r = 0
  let mut j = j_in
  while j >= n {
    j = j - n
    r = r + 1
  }
  while i >= n {
    break
  }
  let k = j + 1 - i + r * n
  let mut x = sums[j + 1].x - sums[i].x
  let mut y = sums[j + 1].y - sums[i].y
  let mut x2 = sums[j + 1].x2 - sums[i].x2
  let mut xy = sums[j + 1].xy - sums[i].xy
  let mut y2 = sums[j + 1].y2 - sums[i].y2
  if r > 0 {
    let rf = r.to_double()
    x = x + rf * sums[n].x
    y = y + rf * sums[n].y
    x2 = x2 + rf * sums[n].x2
    xy = xy + rf * sums[n].xy
    y2 = y2 + rf * sums[n].y2
  }
  let kf = k.to_double()
  let ctr : Vec2 = { x: x / kf, y: y / kf }
  let a = x2 / kf - ctr.x * ctr.x
  let b = xy / kf - ctr.x * ctr.y
  let c = y2 / kf - ctr.y * ctr.y

  // Eigenvalue direction of covariance matrix [[a, b], [b, c]]
  let det_term = (a - c) * (a - c) + 4.0 * b * b
  let lambda2 = 0.5 * (a + c + (if det_term < 0.0 { 0.0 } else { det_term }).sqrt())
  let mut vx = 0.0
  let mut vy = 0.0
  let l2 = lambda2 - a
  let l1 = lambda2 - c
  let abs_l1 = if l1 < 0.0 { -l1 } else { l1 }
  let abs_l2 = if l2 < 0.0 { -l2 } else { l2 }
  let abs_b = if b < 0.0 { -b } else { b }
  if abs_l1 >= abs_l2 && abs_l1 > 1.0e-12 {
    vx = b
    vy = l1
  } else if abs_l2 > 1.0e-12 {
    vx = l2
    vy = b
  } else if abs_b > 1.0e-12 {
    vx = b
    vy = 0.0
  } else {
    vx = 1.0
    vy = 0.0
  }
  let len = (vx * vx + vy * vy).sqrt()
  let dir : Vec2 = if len > 1.0e-12 { { x: vx / len, y: vy / len } } else { { x: 1.0, y: 0.0 } }

  // Unit normal (-dir.y, dir.x)
  let nx = -dir.y
  let ny = dir.x
  let d = -(nx * ctr.x + ny * ctr.y)
  let _ = x0
  let _ = y0
  let q = [nx * nx, nx * ny, nx * d, ny * ny, ny * d, d * d]
  (ctr, dir, q)
}

fn eval_quadform(q : Array[Double], v : Vec2) -> Double {
  q[0] * v.x * v.x + 2.0 * q[1] * v.x * v.y + 2.0 * q[2] * v.x + q[3] * v.y * v.y + 2.0 * q[4] * v.y + q[5]
}

fn adjust_vertices(path : RawPath, poly : OptPolygon) -> Array[Vec2] {
  let m = poly.indices.length()
  let n = path.pts.length()
  let ctrs : Array[Vec2] = []
  let dirs : Array[Vec2] = []
  let qs : Array[Array[Double]] = []

  for i = 0; i < m; i = i + 1 {
    let i0 = poly.indices[i]
    let i1 = poly.indices[(i + 1) % m]
    let j = if i1 <= i0 { i1 + n } else { i1 }
    let (ctr, dir, q) = pointslope_q(path.pts, poly.x0, poly.y0, poly.sums, i0, j)
    ctrs.push(ctr)
    dirs.push(dir)
    qs.push(q)
  }

  let out : Array[Vec2] = []
  for i = 0; i < m; i = i + 1 {
    let prev = (i - 1 + m) % m
    let cur_pt : Vec2 = {
      x: (path.pts[poly.indices[i]].x - poly.x0).to_double(),
      y: (path.pts[poly.indices[i]].y - poly.y0).to_double(),
    }
    let qp = qs[prev]
    let qc = qs[i]
    let q00 = qp[0] + qc[0]
    let q01 = qp[1] + qc[1]
    let q02 = qp[2] + qc[2]
    let q11 = qp[3] + qc[3]
    let q12 = qp[4] + qc[4]
    let det = q00 * q11 - q01 * q01

    let mut best = cur_pt
    if (if det < 0.0 { -det } else { det }) > 1.0e-8 {
      let sx = (-q11 * q02 + q01 * q12) / det
      let sy = (q01 * q02 - q00 * q12) / det
      let dx = sx - cur_pt.x
      let dy = sy - cur_pt.y
      if (if dx < 0.0 { -dx } else { dx }) <= 0.5 &&
         (if dy < 0.0 { -dy } else { dy }) <= 0.5 {
        best = { x: sx, y: sy }
      } else {
        // Clamp to 1x1 box around cur_pt and pick best of boundary samples
        let mut best_val = eval_quadform(qp, cur_pt) + eval_quadform(qc, cur_pt)
        let offs = [-0.5, 0.0, 0.5]
        for ox = 0; ox < 3; ox = ox + 1 {
          for oy = 0; oy < 3; oy = oy + 1 {
            let cand : Vec2 = { x: cur_pt.x + offs[ox], y: cur_pt.y + offs[oy] }
            let val = eval_quadform(qp, cand) + eval_quadform(qc, cand)
            if val < best_val {
              best_val = val
              best = cand
            }
          }
        }
      }
    } else {
      let _ = ctrs[i]
      let _ = dirs[i]
    }
    out.push({ x: best.x + poly.x0.to_double(), y: best.y + poly.y0.to_double() })
  }
  out
}

pub fn trace_smooth_beziers(
  path : RawPath,
  poly : OptPolygon,
  alphamax : Double,
) -> TracedCurve {
  let verts = adjust_vertices(path, poly)
  let m = verts.length()
  let segs : Array[CurveSeg] = []

  let first_mid = pt_lerp(verts[m - 1], verts[0], 0.5)
  for i = 0; i < m; i = i + 1 {
    let i1 = (i + 1) % m
    let i2 = (i + 2) % m
    let p0 = verts[i]
    let p1 = verts[i1]
    let p2 = verts[i2]
    let m01 = pt_lerp(p0, p1, 0.5)
    let m12 = pt_lerp(p1, p2, 0.5)
    let denom = ddenom(p0, p2)
    let mut alpha = 4.0 / 3.0
    if denom > 1.0e-9 {
      let dd = dpara2(p0, p1, p2) / denom
      let abs_dd = if dd < 0.0 { -dd } else { dd }
      let d_val = if abs_dd > 1.0 { 1.0 - 1.0 / abs_dd } else { 0.0 }
      alpha = (4.0 / 3.0) * d_val
    }
    if alpha >= alphamax {
      segs.push(Corner(p1, m12))
    } else {
      let a_clamped = if alpha < 0.55 { 0.55 } else if alpha > 1.0 { 1.0 } else { alpha }
      let t_ctrl = 0.5 + 0.5 * a_clamped
      let c1 = pt_lerp(m01, p1, t_ctrl)
      let c2 = pt_lerp(m12, p1, t_ctrl)
      segs.push(Bezier(c1, c2, m12))
    }
  }

  // Evaluate signed area and arc length of traced cubic Bezier spline
  let mut cur = first_mid
  let mut area = 0.0
  let mut arc = 0.0
  for i = 0; i < segs.length(); i = i + 1 {
    match segs[i] {
      Corner(v, endp) => {
        area = area + (cur.x * v.y - cur.y * v.x) + (v.x * endp.y - v.y * endp.x)
        let d1 = pt_sub(v, cur)
        let d2 = pt_sub(endp, v)
        arc = arc + (d1.x * d1.x + d1.y * d1.y).sqrt() + (d2.x * d2.x + d2.y * d2.y).sqrt()
        cur = endp
      }
      Bezier(c1, c2, endp) => {
        let mut prev = cur
        let steps = 8
        for s = 1; s <= steps; s = s + 1 {
          let t = s.to_double() / steps.to_double()
          let u = 1.0 - t
          let u2 = u * u
          let t2 = t * t
          let px = u2 * u * cur.x + 3.0 * u2 * t * c1.x + 3.0 * u * t2 * c2.x + t2 * t * endp.x
          let py = u2 * u * cur.y + 3.0 * u2 * t * c1.y + 3.0 * u * t2 * c2.y + t2 * t * endp.y
          area = area + (prev.x * py - prev.y * px)
          let dx = px - prev.x
          let dy = py - prev.y
          arc = arc + (dx * dx + dy * dy).sqrt()
          prev = { x: px, y: py }
        }
        cur = endp
      }
    }
  }
  let _ = pt_add
  {
    sign: path.sign,
    start: first_mid,
    segs,
    signed_area: 0.5 * (if area < 0.0 { -area } else { area }),
    arc_length: arc,
  }
}
