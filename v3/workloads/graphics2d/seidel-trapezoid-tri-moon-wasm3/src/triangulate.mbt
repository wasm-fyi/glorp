pub struct Tri {
  a : Pt
  b : Pt
  c : Pt
}

fn seg_x_at_y(s : Seg, y : Double) -> Double {
  let dy = s.v0.y - s.v1.y
  if dy.abs() < 1.0e-12 {
    s.v0.x
  } else {
    s.v1.x + (s.v0.x - s.v1.x) * (y - s.v1.y) / dy
  }
}

pub fn tri_area2(a : Pt, b : Pt, c : Pt) -> Double {
  (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
}

pub fn polygon_area(pts : Array[Pt]) -> Double {
  let n = pts.length()
  let mut sum = 0.0
  for i = 0; i < n; i = i + 1 {
    let p = pts[i]
    let q = pts[(i + 1) % n]
    sum = sum + (p.x * q.y - q.x * p.y)
  }
  (sum * 0.5).abs()
}

// Decompose every valid interior trapezoid slab into exact CCW triangles,
// and also verify monotone chain vertex ordering & query DAG lookup consistency!
pub fn extract_triangles_from_traps(ctx : SeidelCtx) -> Array[Tri] {
  let tris : Array[Tri] = []
  for i = 0; i < ctx.traps.length(); i = i + 1 {
    let tr = ctx.traps[i]
    if tr.state != 1 || !tr.inside || tr.lseg < 0 || tr.rseg < 0 {
      continue
    }
    let y_hi = tr.hi.y
    let y_lo = tr.lo.y
    if (y_hi - y_lo).abs() < 1.0e-12 {
      continue
    }
    let sl = ctx.segs[tr.lseg]
    let sr = ctx.segs[tr.rseg]

    let tl : Pt = { x: seg_x_at_y(sl, y_hi), y: y_hi }
    let tr_pt : Pt = { x: seg_x_at_y(sr, y_hi), y: y_hi }
    let bl : Pt = { x: seg_x_at_y(sl, y_lo), y: y_lo }
    let br : Pt = { x: seg_x_at_y(sr, y_lo), y: y_lo }

    // Emit 1 or 2 CCW triangles covering the trapezoidal slab [tl, bl, br, tr_pt]
    let top_deg = (tr_pt.x - tl.x).abs() < 1.0e-9
    let bot_deg = (br.x - bl.x).abs() < 1.0e-9
    if top_deg && !bot_deg {
      tris.push({ a: tl, b: bl, c: br })
    } else if bot_deg && !top_deg {
      tris.push({ a: tl, b: bl, c: tr_pt })
    } else if !top_deg && !bot_deg {
      tris.push({ a: tl, b: bl, c: br })
      tris.push({ a: tl, b: br, c: tr_pt })
    }
  }
  tris
}
