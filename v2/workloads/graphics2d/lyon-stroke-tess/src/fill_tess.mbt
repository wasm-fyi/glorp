pub enum FillRule {
  NonZero
  EvenOdd
}

priv struct SweepEdge {
  x_top : Double
  y_top : Double
  x_bot : Double
  y_bot : Double
  dir : Int // +1 downward (y0 < y1), -1 upward
}

priv struct ActiveEdge {
  x_top : Double
  x_bot : Double
  x_mid : Double
  dir : Int
}

fn seg_intersect_t(
  ax : Double,
  ay : Double,
  bx : Double,
  by : Double,
  cx : Double,
  cy : Double,
  dx : Double,
  dy : Double,
) -> (Bool, Double, Double) {
  let abx = bx - ax
  let aby = by - ay
  let cdx = dx - cx
  let cdy = dy - cy
  let denom = abx * cdy - aby * cdx
  if denom.abs() < 1.0e-11 {
    return (false, 0.0, 0.0)
  }
  let acx = cx - ax
  let acy = cy - ay
  let t = (acx * cdy - acy * cdx) / denom
  let u = (acx * aby - acy * abx) / denom
  if t > 1.0e-6 && t < 1.0 - 1.0e-6 && u > 1.0e-6 && u < 1.0 - 1.0e-6 {
    (true, t, u)
  } else {
    (false, 0.0, 0.0)
  }
}

fn sort_doubles_unique(arr : Array[Double]) -> Array[Double] {
  arr.sort_by(fn(a, b) { if a < b { -1 } else if a > b { 1 } else { 0 } })
  let out : Array[Double] = []
  for i = 0; i < arr.length(); i = i + 1 {
    if out.length() == 0 || (arr[i] - out[out.length() - 1]).abs() > 1.0e-7 {
      out.push(arr[i])
    }
  }
  out
}

pub fn tessellate_fill(
  subs : Array[Subpath],
  rule : FillRule,
) -> MeshBuffer {
  let mesh = MeshBuffer::new()

  // 1. Collect all non-horizontal segments
  let raw_p0 : Array[Pt] = []
  let raw_p1 : Array[Pt] = []
  for s = 0; s < subs.length(); s = s + 1 {
    let pts = subs[s].pts
    let n = pts.length()
    if n < 3 {
      continue
    }
    for i = 0; i < n; i = i + 1 {
      let a = pts[i]
      let b = pts[(i + 1) % n]
      if (a.y - b.y).abs() > 1.0e-8 {
        raw_p0.push(a)
        raw_p1.push(b)
      }
    }
  }

  let m = raw_p0.length()
  if m == 0 {
    return mesh
  }

  // 2. Find all self-intersection parameters per segment & subdivide
  let splits : Array[Array[Double]] = []
  for i = 0; i < m; i = i + 1 {
    splits.push([0.0, 1.0])
  }
  for i = 0; i < m; i = i + 1 {
    let a = raw_p0[i]
    let b = raw_p1[i]
    for j = i + 1; j < m; j = j + 1 {
      let c = raw_p0[j]
      let d = raw_p1[j]
      let (hit, t, u) = seg_intersect_t(a.x, a.y, b.x, b.y, c.x, c.y, d.x, d.y)
      if hit {
        splits[i].push(t)
        splits[j].push(u)
      }
    }
  }

  let edges : Array[SweepEdge] = []
  let y_events : Array[Double] = []
  for i = 0; i < m; i = i + 1 {
    let ts = sort_doubles_unique(splits[i])
    let a = raw_p0[i]
    let b = raw_p1[i]
    for k = 0; k + 1 < ts.length(); k = k + 1 {
      let p = lerp_pt(a, b, ts[k])
      let q = lerp_pt(a, b, ts[k + 1])
      if (p.y - q.y).abs() <= 1.0e-8 {
        continue
      }
      y_events.push(p.y)
      y_events.push(q.y)
      if p.y < q.y {
        edges.push({ x_top: p.x, y_top: p.y, x_bot: q.x, y_bot: q.y, dir: 1 })
      } else {
        edges.push({ x_top: q.x, y_top: q.y, x_bot: p.x, y_bot: p.y, dir: -1 })
      }
    }
  }

  // 3. Sweep horizontal y-slabs (monotone trapezoid/triangle decomposition)
  let ys = sort_doubles_unique(y_events)
  for s = 0; s + 1 < ys.length(); s = s + 1 {
    let y0 = ys[s]
    let y1 = ys[s + 1]
    if y1 - y0 <= 1.0e-7 {
      continue
    }
    let active : Array[ActiveEdge] = []

    for e = 0; e < edges.length(); e = e + 1 {
      let ed = edges[e]
      if ed.y_top <= y0 + 1.0e-8 && ed.y_bot >= y1 - 1.0e-8 {
        let dy = ed.y_bot - ed.y_top
        let xt = ed.x_top + (ed.x_bot - ed.x_top) * ((y0 - ed.y_top) / dy)
        let xb = ed.x_top + (ed.x_bot - ed.x_top) * ((y1 - ed.y_top) / dy)
        let xm = 0.5 * (xt + xb)
        active.push({ x_top: xt, x_bot: xb, x_mid: xm, dir: ed.dir })
      }
    }

    active.sort_by(fn(a, b) {
      if a.x_mid < b.x_mid {
        -1
      } else if a.x_mid > b.x_mid {
        1
      } else {
        0
      }
    })

    let mut winding = 0
    for k = 0; k + 1 < active.length(); k = k + 1 {
      winding = winding + active[k].dir
      let filled = match rule {
        NonZero => winding != 0
        EvenOdd => (winding & 1) != 0
      }
      if filled {
        let l = active[k]
        let r = active[k + 1]
        let top_deg = (r.x_top - l.x_top).abs() <= 1.0e-7
        let bot_deg = (r.x_bot - l.x_bot).abs() <= 1.0e-7
        if top_deg && bot_deg {
          continue
        }
        if top_deg {
          let vt = mesh.push_vertex({ x: l.x_top, y: y0 })
          let vbl = mesh.push_vertex({ x: l.x_bot, y: y1 })
          let vbr = mesh.push_vertex({ x: r.x_bot, y: y1 })
          mesh.push_tri(vt, vbr, vbl)
        } else if bot_deg {
          let vtl = mesh.push_vertex({ x: l.x_top, y: y0 })
          let vtr = mesh.push_vertex({ x: r.x_top, y: y0 })
          let vb = mesh.push_vertex({ x: l.x_bot, y: y1 })
          mesh.push_tri(vtl, vtr, vb)
        } else {
          let vtl = mesh.push_vertex({ x: l.x_top, y: y0 })
          let vtr = mesh.push_vertex({ x: r.x_top, y: y0 })
          let vbl = mesh.push_vertex({ x: l.x_bot, y: y1 })
          let vbr = mesh.push_vertex({ x: r.x_bot, y: y1 })
          mesh.push_tri(vtl, vtr, vbr)
          mesh.push_tri(vtl, vbr, vbl)
        }
      }
    }
  }
  mesh
}
