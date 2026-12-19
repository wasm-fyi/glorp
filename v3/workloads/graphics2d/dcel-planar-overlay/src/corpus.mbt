// ============================================================================
// Planar Subdivision Corpus (Districts, Courtyard Holes & Parcel Overlay)
// ============================================================================

fn push_ring(
  segs : Array[SegInput],
  pts : Array[(Int, Int)],
  from_a : Bool,
  from_b : Bool,
) -> Unit {
  let n = pts.length()
  for i = 0; i < n; i = i + 1 {
    let j = (i + 1) % n
    let (x0, y0) = pts[i]
    let (x1, y1) = pts[j]
    segs.push({
      a: Pt::from_ints(x0, y0),
      b: Pt::from_ints(x1, y1),
      from_a,
      from_b,
    })
  }
}

fn build_subdivision_corpus() -> Array[SegInput] {
  let segs : Array[SegInput] = []

  // Layer A: Main multi-ring urban map with concave L-shapes, courtyards & islands
  // Outer district 1 with courtyard hole + nested island inside the courtyard
  push_ring(segs, [(0, 0), (120, 0), (120, 100), (0, 100)], true, false)
  push_ring(segs, [(20, 20), (20, 80), (100, 80), (100, 20)], true, false)
  push_ring(segs, [(40, 35), (80, 35), (80, 65), (40, 65)], true, false)

  // Adjacent concave polygon on Layer A sharing vertical edge at x=120
  push_ring(
    segs,
    [(120, 10), (210, 10), (210, 90), (165, 90), (165, 45), (120, 45)],
    true,
    false,
  )

  // Upper chevron polygon on Layer A
  push_ring(
    segs,
    [(15, 115), (95, 115), (135, 155), (75, 185), (15, 160)],
    true,
    false,
  )

  // Layer B: Rotated & overlapping parcel grid + diagonal swath
  push_ring(segs, [(30, -15), (150, 25), (130, 135), (10, 95)], false, true)
  push_ring(segs, [(50, 45), (110, 45), (90, 110), (50, 110)], false, true)
  // Hole inside Layer B parcel
  push_ring(segs, [(65, 58), (65, 76), (88, 76), (88, 58)], false, true)
  // Overlapping cross-band
  push_ring(segs, [(95, 25), (195, 25), (195, 135), (95, 135)], false, true)
  // Upper-right diamond
  push_ring(segs, [(145, 70), (225, 120), (175, 190), (105, 140)], false, true)

  segs
}
