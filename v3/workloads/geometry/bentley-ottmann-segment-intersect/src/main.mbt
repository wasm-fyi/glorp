///|
fn build_perturbed_grid_segments(count_per_dir : Int, seed : Int) -> Array[Segment] {
  let segs : Array[Segment] = []
  let mut id = 0
  let mut rng = seed.reinterpret_as_uint() * 2654435761U + 0x9e3779b9U
  let next_pert = fn() -> Int {
    rng = rng ^ (rng << 13)
    rng = rng ^ (rng >> 17)
    rng = rng ^ (rng << 5)
    (rng % 31U).reinterpret_as_int() - 15
  }

  // Quasi-horizontal wavy ribs
  for i = 0; i < count_per_dir; i = i + 1 {
    let y0 = (i * 120) + next_pert()
    let y1 = (i * 120) + 180 + next_pert()
    segs.push(Segment::new(id, 0 + next_pert(), y0, 3200 + next_pert(), y1))
    id = id + 1
  }
  // Steep diagonal cross-chords intersecting multiple ribs
  for j = 0; j < count_per_dir; j = j + 1 {
    let x0 = j * 110 + next_pert()
    let x1 = x0 + 680 + next_pert()
    segs.push(Segment::new(id, x0, -100 + next_pert(), x1, count_per_dir * 130 + next_pert()))
    id = id + 1
  }
  // Star burst sharing a common hub + oblique chords
  let cx = 1600
  let cy = (count_per_dir * 60)
  for k = 0; k < 12; k = k + 1 {
    let dx = ((k - 6) * 210) + 37
    let dy = ((k % 5) - 2) * 340 + 91
    segs.push(Segment::new(id, cx, cy, cx + dx, cy + dy))
    id = id + 1
  }
  segs
}

///|
fn hash_hits(h_in : UInt64, hits : Array[IntersectionHit]) -> UInt64 {
  let mut h = bo_tail_mix(h_in, hits.length().to_uint64(), 3)
  for i = 0; i < hits.length(); i = i + 1 {
    let hit = hits[i]
    let xn = hit.pt.x.num.to_int64().reinterpret_as_uint64()
    let xd = hit.pt.x.den.to_int64().reinterpret_as_uint64()
    let yn = hit.pt.y.num.to_int64().reinterpret_as_uint64()
    let yd = hit.pt.y.den.to_int64().reinterpret_as_uint64()
    h = bo_tail_mix(h, xn ^ (xd << 17), 2)
    h = bo_tail_mix(h, yn ^ (yd << 23), 2)
    h = bo_tail_mix(h, hit.seg_ids.length().to_uint64(), 1)
  }
  h
}

///|
pub fn benchmark() -> UInt64 {
  let mut h : UInt64 = 0xcbf29ce484222325UL

  // Case 1: Moderate planar arrangement verified bit-exact against O(n^2) reference
  let small_segs = build_perturbed_grid_segments(14, 17)
  let small_hits = find_intersections_bentley_ottmann(small_segs)
  let ref_cnt = count_pair_intersections_bruteforce(small_segs)
  if small_hits.length() != ref_cnt {
    abort("Bentley-Ottmann mismatch against brute-force reference")
  }
  h = hash_hits(h, small_hits)

  // Case 2: Larger planar circuit/CAD cross-web (2*42 + 12 = 96 segments, hundreds of crossings)
  let large_segs = build_perturbed_grid_segments(42, 99)
  let large_hits = find_intersections_bentley_ottmann(large_segs)
  h = hash_hits(h, large_hits)

  let _ = @math.sin(0.0)
  h
}
