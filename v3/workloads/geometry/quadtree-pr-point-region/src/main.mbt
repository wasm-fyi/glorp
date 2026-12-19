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

pub fn benchmark() -> UInt64 {
  let world : AABB = { cx: 512.0, cy: 512.0, hw: 512.0, hh: 512.0 }
  let qt = QuadTree::new(world, 6, 10)
  let rng : Ref[UInt64] = { val: 0x51A0_2D00_2026_0001UL }

  let live : Array[Point2] = []
  let max_r = 12.0

  // 1. Insert 640 clustered + spiral + scattered points
  for i = 0; i < 640; i = i + 1 {
    let (x, y) = if i < 240 {
      // Spiral cluster around (320, 680)
      let t = i.to_double() * 0.14
      let rad = 8.0 + i.to_double() * 0.95
      (
        320.0 + rad * @math.cos(t) + (unit_f64(rng) - 0.5) * 9.0,
        680.0 + rad * @math.sin(t) + (unit_f64(rng) - 0.5) * 9.0,
      )
    } else if i < 440 {
      // Dense Gaussian-like city hub around (740, 290)
      let u1 = unit_f64(rng) + unit_f64(rng) + unit_f64(rng) - 1.5
      let u2 = unit_f64(rng) + unit_f64(rng) + unit_f64(rng) - 1.5
      (740.0 + u1 * 85.0, 290.0 + u2 * 85.0)
    } else {
      // Background field
      (8.0 + unit_f64(rng) * 1008.0, 8.0 + unit_f64(rng) * 1008.0)
    }
    let cx = if x < 1.0 { 1.0 } else if x > 1023.0 { 1023.0 } else { x }
    let cy = if y < 1.0 { 1.0 } else if y > 1023.0 { 1023.0 } else { y }
    let rad = 2.0 + unit_f64(rng) * 10.0
    let pt : Point2 = { id: i, x: cx, y: cy, radius: rad }
    qt.insert(pt)
    live.push(pt)
  }

  let mut h = 0xcbf29ce484222325UL
  let (n0, p0, d0) = qt.stats()
  h = fnv_mix(h, n0.to_uint64())
  h = fnv_mix(h, p0.to_uint64())
  h = fnv_mix(h, d0.to_uint64())

  // 2. Dynamic deletions (remove every 7th point -> 91 removals triggering collapsing)
  let remaining : Array[Point2] = []
  for i = 0; i < live.length(); i = i + 1 {
    let p = live[i]
    if i % 7 == 0 {
      let ok = qt.remove(p.id, p.x, p.y)
      if !ok {
        return 0xDEAD_0001UL
      }
    } else {
      remaining.push(p)
    }
  }

  // 3. Re-insert 80 shifted dynamic points
  for k = 0; k < 80; k = k + 1 {
    let nx = 40.0 + unit_f64(rng) * 940.0
    let ny = 40.0 + unit_f64(rng) * 940.0
    let pt : Point2 = {
      id: 1000 + k,
      x: nx,
      y: ny,
      radius: 3.0 + unit_f64(rng) * 8.0,
    }
    qt.insert(pt)
    remaining.push(pt)
  }

  let (n1, p1, d1) = qt.stats()
  if p1 != remaining.length() {
    return 0xDEAD_0002UL
  }
  h = fnv_mix(h, n1.to_uint64())
  h = fnv_mix(h, p1.to_uint64())
  h = fnv_mix(h, d1.to_uint64())

  // 4. Viewport AABB range queries verified against exact linear scan
  for q = 0; q < 24; q = q + 1 {
    let vx = 80.0 + unit_f64(rng) * 860.0
    let vy = 80.0 + unit_f64(rng) * 860.0
    let hw = 25.0 + unit_f64(rng) * 110.0
    let hh = 25.0 + unit_f64(rng) * 110.0
    let rect : AABB = { cx: vx, cy: vy, hw, hh }
    let res = qt.query_range(rect)
    let mut ref_count = 0
    for i = 0; i < remaining.length(); i = i + 1 {
      if rect.contains(remaining[i].x, remaining[i].y) {
        ref_count = ref_count + 1
      }
    }
    if res.length() != ref_count {
      return 0xDEAD_0003UL
    }
    let mut id_xor = 0UL
    for i = 0; i < res.length(); i = i + 1 {
      id_xor = id_xor ^ (res[i].id.to_uint64() * 2654435761UL)
    }
    h = fnv_mix(h, res.length().to_uint64())
    h = fnv_mix(h, id_xor)
  }

  // 5. Circular disc collision queries
  for c = 0; c < 36; c = c + 1 {
    let qx = 120.0 + unit_f64(rng) * 780.0
    let qy = 120.0 + unit_f64(rng) * 780.0
    let qr = 15.0 + unit_f64(rng) * 40.0
    let hits = qt.query_collisions(qx, qy, qr, max_r)
    let mut id_xor = 0UL
    for i = 0; i < hits.length(); i = i + 1 {
      id_xor = id_xor ^ (hits[i].to_uint64() * 11400714819323198485UL)
    }
    h = fnv_mix(h, hits.length().to_uint64())
    h = fnv_mix(h, id_xor)
  }

  h
}
