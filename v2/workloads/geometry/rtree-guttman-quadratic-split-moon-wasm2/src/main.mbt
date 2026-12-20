fn fnv_mix(h : UInt64, v : UInt64) -> UInt64 {
  let x = (h ^ v) * 1099511628211UL
  x ^ (x >> 29)
}

fn lcg_next(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val * 6364136223846793005UL + 1442695040888963407UL
  state.val
}

fn unit_f64(state : Ref[UInt64]) -> Double {
  let v = (lcg_next(state) >> 11) & 0x1fffffUL
  v.to_double() / 2097152.0
}

fn make_box(rng : Ref[UInt64], cx : Double, cy : Double, cz : Double, span : Double) -> Box3 {
  let hx = 1.5 + unit_f64(rng) * span
  let hy = 1.5 + unit_f64(rng) * span
  let hz = 1.5 + unit_f64(rng) * span
  {
    min_x: cx - hx,
    min_y: cy - hy,
    min_z: cz - hz,
    max_x: cx + hx,
    max_y: cy + hy,
    max_z: cz + hz,
  }
}

pub fn benchmark() -> UInt64 {
  let tree = RTree::new(3, 7)
  let rng : Ref[UInt64] = { val: 0x27EE_1984_2026_0002UL }
  let live : Array[RLeafItem] = []

  // 1. Insert 520 3D AABBs along helical + clustered urban blocks
  for i = 0; i < 520; i = i + 1 {
    let t = i.to_double() * 0.11
    let (cx, cy, cz, span) = if i < 260 {
      (
        250.0 + 170.0 * @math.cos(t) + (unit_f64(rng) - 0.5) * 35.0,
        250.0 + 170.0 * @math.sin(t) + (unit_f64(rng) - 0.5) * 35.0,
        40.0 + i.to_double() * 0.65,
        14.0,
      )
    } else {
      (
        20.0 + unit_f64(rng) * 460.0,
        20.0 + unit_f64(rng) * 460.0,
        10.0 + unit_f64(rng) * 200.0,
        22.0,
      )
    }
    let bbox = make_box(rng, cx, cy, cz, span)
    tree.insert(i, bbox)
    live.push({ id: i, bbox })
  }

  let mut h = 0xcbf29ce484222325UL
  let (n0, c0, h0) = tree.stats()
  if c0 != 520 || h0 < 3 {
    return 0xDEAD_1001UL
  }
  h = fnv_mix(h, n0.to_uint64())
  h = fnv_mix(h, c0.to_uint64())
  h = fnv_mix(h, h0.to_uint64())

  // 2. Delete 120 items (every 4th up to 480) exercising CondenseTree reinsertion
  let remaining : Array[RLeafItem] = []
  for i = 0; i < live.length(); i = i + 1 {
    let it = live[i]
    if i < 480 && i % 4 == 0 {
      if !tree.delete(it.id, it.bbox) {
        return 0xDEAD_1002UL
      }
    } else {
      remaining.push(it)
    }
  }

  // 3. Reinsert 90 dynamic bounding boxes
  for k = 0; k < 90; k = k + 1 {
    let cx = 30.0 + unit_f64(rng) * 440.0
    let cy = 30.0 + unit_f64(rng) * 440.0
    let cz = 15.0 + unit_f64(rng) * 180.0
    let bbox = make_box(rng, cx, cy, cz, 18.0)
    let id = 2000 + k
    tree.insert(id, bbox)
    remaining.push({ id, bbox })
  }

  let (n1, c1, h1) = tree.stats()
  if c1 != remaining.length() {
    return 0xDEAD_1003UL
  }
  h = fnv_mix(h, n1.to_uint64())
  h = fnv_mix(h, c1.to_uint64())
  h = fnv_mix(h, h1.to_uint64())

  // 4. Overlap queries verified against exact brute-force scan
  for q = 0; q < 18; q = q + 1 {
    let qbox = make_box(
      rng,
      40.0 + unit_f64(rng) * 420.0,
      40.0 + unit_f64(rng) * 420.0,
      20.0 + unit_f64(rng) * 170.0,
      48.0,
    )
    let hits = tree.query_overlap(qbox)
    let mut ref_cnt = 0
    for i = 0; i < remaining.length(); i = i + 1 {
      if remaining[i].bbox.intersects(qbox) {
        ref_cnt = ref_cnt + 1
      }
    }
    if hits.length() != ref_cnt {
      return 0xDEAD_1004UL
    }
    let mut id_xor = 0UL
    for i = 0; i < hits.length(); i = i + 1 {
      id_xor = id_xor ^ (hits[i].to_uint64() * 2654435761UL)
    }
    h = fnv_mix(h, hits.length().to_uint64())
    h = fnv_mix(h, id_xor)
  }

  // 5. Best-first 6-NN spatial queries via PriorityQueue
  for q = 0; q < 14; q = q + 1 {
    let px = 50.0 + unit_f64(rng) * 400.0
    let py = 50.0 + unit_f64(rng) * 400.0
    let pz = 20.0 + unit_f64(rng) * 160.0
    let nn = tree.knn(px, py, pz, 6)
    if nn.length() != 6 {
      return 0xDEAD_1005UL
    }
    for i = 0; i < nn.length(); i = i + 1 {
      h = fnv_mix(h, nn[i].to_uint64())
    }
  }

  h
}
