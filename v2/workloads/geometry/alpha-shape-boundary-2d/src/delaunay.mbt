pub struct Pt2 {
  x : Double
  y : Double
}

pub struct Tri {
  a : Int
  b : Int
  c : Int
  r : Double
  cx : Double
  cy : Double
}

priv struct RawTri {
  a : Int
  b : Int
  c : Int
  cx : Double
  cy : Double
  r2 : Double
  mut bad : Bool
}

priv struct RawEdge {
  u : Int
  v : Int
  mut dup : Bool
}

fn orient2d(ax : Double, ay : Double, bx : Double, by : Double, cx : Double, cy : Double) -> Double {
  (bx - ax) * (cy - ay) - (by - ay) * (cx - ax)
}

fn circumcircle(ax : Double, ay : Double, bx : Double, by : Double, cx : Double, cy : Double) -> (Double, Double, Double) {
  let d = 2.0 * (ax * (by - cy) + bx * (cy - ay) + cx * (ay - by))
  if d.abs() < 1.0e-18 {
    return (0.0, 0.0, 1.0e30)
  }
  let a2 = ax * ax + ay * ay
  let b2 = bx * bx + by * by
  let c2 = cx * cx + cy * cy
  let ux = (a2 * (by - cy) + b2 * (cy - ay) + c2 * (ay - by)) / d
  let uy = (a2 * (cx - bx) + b2 * (ax - cx) + c2 * (bx - ax)) / d
  let dx = ax - ux
  let dy = ay - uy
  (ux, uy, dx * dx + dy * dy)
}

fn make_raw_tri(pts : Array[Pt2], a : Int, b : Int, c : Int) -> RawTri {
  let pa = pts[a]
  let pb = pts[b]
  let pc = pts[c]
  let (i0, i1, i2) = if orient2d(pa.x, pa.y, pb.x, pb.y, pc.x, pc.y) < 0.0 {
    (a, c, b)
  } else {
    (a, b, c)
  }
  let p0 = pts[i0]
  let p1 = pts[i1]
  let p2 = pts[i2]
  let (cx, cy, r2) = circumcircle(p0.x, p0.y, p1.x, p1.y, p2.x, p2.y)
  { a: i0, b: i1, c: i2, cx, cy, r2, bad: false }
}

/// Bowyer-Watson 2D Delaunay triangulation returning triangles with exact circumcenters & circumradii.
pub fn delaunay_2d(input_pts : Array[Pt2]) -> Array[Tri] {
  let n = input_pts.length()
  if n < 3 {
    return []
  }

  let mut min_x = input_pts[0].x
  let mut max_x = min_x
  let mut min_y = input_pts[0].y
  let mut max_y = min_y
  for i = 1; i < n; i = i + 1 {
    let p = input_pts[i]
    if p.x < min_x { min_x = p.x }
    if p.x > max_x { max_x = p.x }
    if p.y < min_y { min_y = p.y }
    if p.y > max_y { max_y = p.y }
  }

  let dx = max_x - min_x
  let dy = max_y - min_y
  let dmax = if dx > dy { dx } else { dy }
  let mid_x = 0.5 * (min_x + max_x)
  let mid_y = 0.5 * (min_y + max_y)
  let span = if dmax > 1.0e-6 { dmax } else { 1.0 }

  let pts : Array[Pt2] = Array::make(n + 3, { x: 0.0, y: 0.0 })
  for i = 0; i < n; i = i + 1 {
    pts[i] = input_pts[i]
  }
  // Super-triangle vertices at indices n, n+1, n+2
  pts[n]     = { x: mid_x - 20.0 * span, y: mid_y - 10.0 * span }
  pts[n + 1] = { x: mid_x,               y: mid_y + 25.0 * span }
  pts[n + 2] = { x: mid_x + 20.0 * span, y: mid_y - 10.0 * span }

  let mut tris : Array[RawTri] = [make_raw_tri(pts, n, n + 1, n + 2)]

  for p_idx = 0; p_idx < n; p_idx = p_idx + 1 {
    let p = pts[p_idx]
    let edges : Array[RawEdge] = []
    let tlen = tris.length()

    for ti = 0; ti < tlen; ti = ti + 1 {
      let t = tris[ti]
      let ex = p.x - t.cx
      let ey = p.y - t.cy
      if ex * ex + ey * ey <= t.r2 * (1.0 + 1.0e-11) {
        t.bad = true
        edges.push({ u: t.a, v: t.b, dup: false })
        edges.push({ u: t.b, v: t.c, dup: false })
        edges.push({ u: t.c, v: t.a, dup: false })
      }
    }

    // Remove interior shared edges of the polygonal insertion cavity
    let elen = edges.length()
    for i = 0; i < elen; i = i + 1 {
      if edges[i].dup {
        continue
      }
      let u1 = edges[i].u
      let v1 = edges[i].v
      for j = i + 1; j < elen; j = j + 1 {
        let u2 = edges[j].u
        let v2 = edges[j].v
        if (u1 == u2 && v1 == v2) || (u1 == v2 && v1 == u2) {
          edges[i].dup = true
          edges[j].dup = true
        }
      }
    }

    let next_tris : Array[RawTri] = []
    for ti = 0; ti < tlen; ti = ti + 1 {
      if !tris[ti].bad {
        next_tris.push(tris[ti])
      }
    }
    for i = 0; i < elen; i = i + 1 {
      if !edges[i].dup {
        next_tris.push(make_raw_tri(pts, edges[i].u, edges[i].v, p_idx))
      }
    }
    tris = next_tris
  }

  let out : Array[Tri] = []
  let final_len = tris.length()
  for ti = 0; ti < final_len; ti = ti + 1 {
    let t = tris[ti]
    if t.a < n && t.b < n && t.c < n {
      out.push({
        a: t.a,
        b: t.b,
        c: t.c,
        r: t.r2.sqrt(),
        cx: t.cx,
        cy: t.cy,
      })
    }
  }
  out
}
