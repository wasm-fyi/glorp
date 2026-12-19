/// Minkowski / miter-bevel polygon offsetting resolved via Vatti Union pass.
pub fn offset_polygon(
  ring : Array[IPoint],
  delta : Double,
  miter_limit : Double,
) -> Array[Array[IPoint]] raise ClipError {
  let n = ring.length()
  if n < 3 {
    raise DegenerateRing
  }
  // Ensure positive orientation for outward normal
  let area2 = poly_signed_area2(ring)
  let sign = if area2 >= 0L { 1.0 } else { -1.0 }

  let raw_offset : Array[IPoint] = []
  for i = 0; i < n; i = i + 1 {
    let p_prev = ring[(i + n - 1) % n]
    let p_cur = ring[i]
    let p_next = ring[(i + 1) % n]

    let dx0 = (p_cur.x - p_prev.x).to_double()
    let dy0 = (p_cur.y - p_prev.y).to_double()
    let l0 = (dx0 * dx0 + dy0 * dy0).sqrt()
    let dx1 = (p_next.x - p_cur.x).to_double()
    let dy1 = (p_next.y - p_cur.y).to_double()
    let l1 = (dx1 * dx1 + dy1 * dy1).sqrt()
    if l0 < 1.0e-6 || l1 < 1.0e-6 {
      continue
    }

    // Outward unit normals for CCW ring
    let n0x = sign * dy0 / l0
    let n0y = -sign * dx0 / l0
    let n1x = sign * dy1 / l1
    let n1y = -sign * dx1 / l1

    let bx = n0x + n1x
    let by = n0y + n1y
    let blen2 = bx * bx + by * by
    let dot = n0x * n1x + n0y * n1y

    if delta > 0.0 && dot < 0.99 && 1.0 + dot > 0.01 &&
      (2.0 / (1.0 + dot)).sqrt() <= miter_limit && blen2 > 1.0e-8 {
      let scale = delta / (0.5 * blen2)
      raw_offset.push(
        ipoint(
          p_cur.x + (bx * scale).round().to_int64(),
          p_cur.y + (by * scale).round().to_int64(),
        ),
      )
    } else {
      // Bevel join at sharp reflex/acute spike
      raw_offset.push(
        ipoint(
          p_cur.x + (n0x * delta).round().to_int64(),
          p_cur.y + (n0y * delta).round().to_int64(),
        ),
      )
      raw_offset.push(
        ipoint(
          p_cur.x + (n1x * delta).round().to_int64(),
          p_cur.y + (n1y * delta).round().to_int64(),
        ),
      )
    }
  }

  let vc = VattiClipper::new(Union, NonZero)
  vc.add_polygon(raw_offset, Subject)
  vc.execute()
}
