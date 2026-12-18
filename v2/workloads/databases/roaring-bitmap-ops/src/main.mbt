fn fnv1a_u32(h : UInt, v : UInt) -> UInt {
  let mut x = h
  x = (x ^ (v & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 8) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 16) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 24) & 0xFFU)) * 16777619U
  x
}

fn xorshift32(state : UInt) -> UInt {
  let mut x = state
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  x
}

fn build_synthetic_bitmap(seed : UInt, stride_bias : UInt) -> RoaringBitmap {
  let bm = RoaringBitmap::new()
  let mut rng = seed

  // 1. Sparse array containers across high keys 0..3
  for i = 0; i < 1200; i = i + 1 {
    rng = xorshift32(rng)
    let hi = rng & 3U
    let lo = (rng >> 8) & 0xFFFFU
    bm.add((hi << 16) | lo)
  }

  // 2. Dense bitset containers (high keys 4 and 5: > 4096 distinct keys each)
  for i = 0; i < 7500; i = i + 1 {
    rng = xorshift32(rng)
    let hi = 4U + (rng & 1U)
    let lo = ((i.reinterpret_as_uint() * stride_bias) ^ (rng >> 10)) & 0xFFFFU
    bm.add((hi << 16) | lo)
  }

  // 3. Contiguous run containers across high keys 6..9
  for r = 0; r < 24; r = r + 1 {
    rng = xorshift32(rng)
    let base = (6U + (r.reinterpret_as_uint() & 3U)) << 16
    let start = (rng & 0x7FFFU)
    let len = 120U + ((rng >> 16) & 0x07FFU)
    bm.add_range(base | start, base | (start + len))
  }

  bm.run_optimize()
  bm
}

pub fn benchmark() -> UInt {
  let a = build_synthetic_bitmap(0x13579BDFU, 7U)
  let b = build_synthetic_bitmap(0x2468ACE1U, 11U)
  let c = build_synthetic_bitmap(0xCAFEBABEU, 13U)

  // Compound set algebra: ((A | B) & C) \ (A & B)
  let ab_union = a.union(b)
  let ab_inter = a.intersect(b)
  let abc = ab_union.intersect(c)
  let result = abc.difference(ab_inter)
  result.run_optimize()

  let mut hash = 2166136261U
  hash = fnv1a_u32(hash, a.cardinality())
  hash = fnv1a_u32(hash, b.cardinality())
  hash = fnv1a_u32(hash, c.cardinality())
  hash = fnv1a_u32(hash, ab_union.cardinality())
  hash = fnv1a_u32(hash, ab_inter.cardinality())
  hash = fnv1a_u32(hash, abc.cardinality())
  hash = fnv1a_u32(hash, result.cardinality())

  // Exercise rank() and contains() across all container types
  let mut rng = 0xDEADBEEFU
  for i = 0; i < 256; i = i + 1 {
    rng = xorshift32(rng)
    let q = ((rng % 10U) << 16) | ((rng >> 8) & 0xFFFFU)
    let r = result.rank(q)
    let hit : UInt = if result.contains(q) { 1U } else { 0U }
    hash = fnv1a_u32(hash, (r << 1) | hit)
  }

  // Exercise select() evenly across result cardinality
  let card = result.cardinality()
  if card > 0U {
    let step = if card > 128U { card / 128U } else { 1U }
    let mut k = 0U
    while k < card {
      let elem = result.select(k)
      hash = fnv1a_u32(hash, elem)
      k = k + step
    }
  }

  hash
}
