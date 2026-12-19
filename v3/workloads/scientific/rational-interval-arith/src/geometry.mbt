///| Ill-conditioned geometric predicates with certified interval filter -> exact Rat fallback.

pub struct Pt2 {
  x : Rat
  y : Rat
}

///| 2D orientation sign((b - a) x (c - a)) using interval filter + exact BigInt Rat escalation.
pub fn orient2d_certified(
  a : Pt2,
  b : Pt2,
  c : Pt2,
) -> (Int, Bool) {
  let dx1 = b.x.to_interval().sub(a.x.to_interval())
  let dy1 = b.y.to_interval().sub(a.y.to_interval())
  let dx2 = c.x.to_interval().sub(a.x.to_interval())
  let dy2 = c.y.to_interval().sub(a.y.to_interval())
  let det_iv = Interval::det2(dx1, dy1, dx2, dy2)

  if !det_iv.contains_zero() {
    let s = if det_iv.lo > 0.0 { 1 } else { -1 }
    return (s, false)
  }

  // Escalate to exact zero-drift BigInt rational arithmetic
  let ex = b.x.sub(a.x).mul(c.y.sub(a.y)).sub(b.y.sub(a.y).mul(c.x.sub(a.x)))
  let z = bi_zero()
  let s = if ex.num > z { 1 } else if ex.num < z { -1 } else { 0 }
  (s, true)
}

pub fn orient2d_exact(a : Pt2, b : Pt2, c : Pt2) -> Int {
  let ex = b.x.sub(a.x).mul(c.y.sub(a.y)).sub(b.y.sub(a.y).mul(c.x.sub(a.x)))
  let z = bi_zero()
  if ex.num > z { 1 } else if ex.num < z { -1 } else { 0 }
}

///| 2D Delaunay incircle predicate (determinant of lifted paraboloid differences).
pub fn incircle_certified(
  a : Pt2,
  b : Pt2,
  c : Pt2,
  d : Pt2,
) -> (Int, Bool) {
  let adx = a.x.to_interval().sub(d.x.to_interval())
  let ady = a.y.to_interval().sub(d.y.to_interval())
  let bdx = b.x.to_interval().sub(d.x.to_interval())
  let bdy = b.y.to_interval().sub(d.y.to_interval())
  let cdx = c.x.to_interval().sub(d.x.to_interval())
  let cdy = c.y.to_interval().sub(d.y.to_interval())

  let alift = adx.mul(adx).add(ady.mul(ady))
  let blift = bdx.mul(bdx).add(bdy.mul(bdy))
  let clift = cdx.mul(cdx).add(cdy.mul(cdy))

  let det_iv = alift.mul(Interval::det2(bdx, bdy, cdx, cdy))
    .sub(blift.mul(Interval::det2(adx, ady, cdx, cdy)))
    .add(clift.mul(Interval::det2(adx, ady, bdx, bdy)))

  if !det_iv.contains_zero() {
    let s = if det_iv.lo > 0.0 { 1 } else { -1 }
    return (s, false)
  }

  let r_adx = a.x.sub(d.x)
  let r_ady = a.y.sub(d.y)
  let r_bdx = b.x.sub(d.x)
  let r_bdy = b.y.sub(d.y)
  let r_cdx = c.x.sub(d.x)
  let r_cdy = c.y.sub(d.y)

  let r_al = r_adx.mul(r_adx).add(r_ady.mul(r_ady))
  let r_bl = r_bdx.mul(r_bdx).add(r_bdy.mul(r_bdy))
  let r_cl = r_cdx.mul(r_cdx).add(r_cdy.mul(r_cdy))

  let m_bc = r_bdx.mul(r_cdy).sub(r_bdy.mul(r_cdx))
  let m_ac = r_adx.mul(r_cdy).sub(r_ady.mul(r_cdx))
  let m_ab = r_adx.mul(r_bdy).sub(r_ady.mul(r_bdx))

  let ex = r_al.mul(m_bc).sub(r_bl.mul(m_ac)).add(r_cl.mul(m_ab))
  let z = bi_zero()
  let s = if ex.num > z { 1 } else if ex.num < z { -1 } else { 0 }
  (s, true)
}

pub fn incircle_exact(a : Pt2, b : Pt2, c : Pt2, d : Pt2) -> Int {
  let r_adx = a.x.sub(d.x)
  let r_ady = a.y.sub(d.y)
  let r_bdx = b.x.sub(d.x)
  let r_bdy = b.y.sub(d.y)
  let r_cdx = c.x.sub(d.x)
  let r_cdy = c.y.sub(d.y)

  let r_al = r_adx.mul(r_adx).add(r_ady.mul(r_ady))
  let r_bl = r_bdx.mul(r_bdx).add(r_bdy.mul(r_bdy))
  let r_cl = r_cdx.mul(r_cdx).add(r_cdy.mul(r_cdy))

  let m_bc = r_bdx.mul(r_cdy).sub(r_bdy.mul(r_cdx))
  let m_ac = r_adx.mul(r_cdy).sub(r_ady.mul(r_cdx))
  let m_ab = r_adx.mul(r_bdy).sub(r_ady.mul(r_bdx))

  let ex = r_al.mul(m_bc).sub(r_bl.mul(m_ac)).add(r_cl.mul(m_ab))
  let z = bi_zero()
  if ex.num > z { 1 } else if ex.num < z { -1 } else { 0 }
}
