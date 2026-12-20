fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quantize(v : Double) -> UInt64 {
  (v * 1000.0).to_int64().reinterpret_as_uint64()
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL

  // Test 1: Box domain [0, 100] x [0, 100] with 90 weighted sites + 3 Lloyd/weight steps
  let box_dom = make_domain_box(100.0, 100.0)
  let (box_area, _) = polygon_area_and_centroid(box_dom)
  let sites1 = generate_sites(90, 2.0, 98.0, 2.0, 98.0, 320.0, 101UL)

  for step = 0; step < 3; step = step + 1 {
    let cells = build_power_diagram(sites1, box_dom)
    let mut sum_area = 0.0
    let mut total_verts = 0
    let mut hidden_count = 0
    for i = 0; i < cells.length(); i = i + 1 {
      let c = cells[i]
      sum_area = sum_area + c.area
      total_verts = total_verts + c.verts.length()
      if c.verts.length() == 0 {
        hidden_count = hidden_count + 1
      } else {
        // Weighted Lloyd relaxation: nudge active site toward its cell centroid
        sites1[i].x = sites1[i].x * 0.5 + c.centroid.x * 0.5
        sites1[i].y = sites1[i].y * 0.5 + c.centroid.y * 0.5
      }
      hash = fnv1a_u64(hash, quantize(c.area))
    }
    let diff = if sum_area > box_area {
      sum_area - box_area
    } else {
      box_area - sum_area
    }
    if diff > 1.0e-3 {
      return 0xDEAD1000UL | step.to_uint64()
    }
    hash = fnv1a_u64(hash, total_verts.to_uint64())
    hash = fnv1a_u64(hash, hidden_count.to_uint64())
  }

  // Test 2: Octagonal domain (R = 80) with 110 strongly weighted sites
  let oct_dom = make_domain_octagon(80.0)
  let (oct_area, _) = polygon_area_and_centroid(oct_dom)
  let sites2 = generate_sites(110, -50.0, 50.0, -50.0, 50.0, 650.0, 2026UL)
  let cells2 = build_power_diagram(sites2, oct_dom)
  let mut sum_area2 = 0.0
  let mut total_verts2 = 0
  for i = 0; i < cells2.length(); i = i + 1 {
    sum_area2 = sum_area2 + cells2[i].area
    total_verts2 = total_verts2 + cells2[i].verts.length()
    hash = fnv1a_u64(hash, quantize(cells2[i].centroid.x))
    hash = fnv1a_u64(hash, quantize(cells2[i].centroid.y))
  }
  let diff2 = if sum_area2 > oct_area {
    sum_area2 - oct_area
  } else {
    oct_area - sum_area2
  }
  if diff2 > 1.0e-3 {
    return 0xDEAD2000UL
  }
  hash = fnv1a_u64(hash, total_verts2.to_uint64())
  hash
}
