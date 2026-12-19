priv struct AliasTable {
  n : Int
  prob : Array[Double]
  alias_idx : Array[Int]
  total_weight : Double
}

fn next_u64(rng : Ref[UInt64]) -> UInt64 {
  let mut x = rng.val
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  rng.val = x
  x
}

fn next_f64(rng : Ref[UInt64]) -> Double {
  let v = next_u64(rng) >> 11
  v.to_double() / 9007199254740992.0
}

fn AliasTable::build(weights : Array[Double]) -> AliasTable {
  let n = weights.length()
  let prob = Array::make(n, 0.0)
  let alias_idx = Array::make(n, 0)
  let mut total = 0.0
  for i = 0; i < n; i = i + 1 {
    total += weights[i]
  }
  let scaled = Array::make(n, 0.0)
  let small : @deque.Deque[Int] = @deque.Deque::new()
  let large : @deque.Deque[Int] = @deque.Deque::new()

  let inv_avg = n.to_double() / total
  for i = 0; i < n; i = i + 1 {
    let p = weights[i] * inv_avg
    scaled[i] = p
    if p < 1.0 {
      small.push_back(i)
    } else {
      large.push_back(i)
    }
  }

  while !small.is_empty() && !large.is_empty() {
    let l = small.pop_front().unwrap()
    let g = large.pop_front().unwrap()
    prob[l] = scaled[l]
    alias_idx[l] = g
    let rem = (scaled[g] + scaled[l]) - 1.0
    scaled[g] = rem
    if rem < 1.0 {
      small.push_back(g)
    } else {
      large.push_back(g)
    }
  }

  while !large.is_empty() {
    let g = large.pop_front().unwrap()
    prob[g] = 1.0
    alias_idx[g] = g
  }
  while !small.is_empty() {
    let l = small.pop_front().unwrap()
    prob[l] = 1.0
    alias_idx[l] = l
  }

  { n, prob, alias_idx, total_weight: total }
}

fn AliasTable::sample(self : AliasTable, rng : Ref[UInt64]) -> Int {
  let r = next_u64(rng)
  let i = (r % self.n.to_uint64()).to_int()
  let coin = ((next_u64(rng) >> 11).to_double()) / 9007199254740992.0
  if coin < self.prob[i] {
    i
  } else {
    self.alias_idx[i]
  }
}

priv struct PityEngine {
  base_rate : Double
  soft_start : Int
  soft_slope : Double
  hard_limit : Int
  mut pity_counter : Int
  mut guaranteed_featured : Bool
  mut max_drought : Int
  mut total_draws : Int
  mut mythic_hits : Int
  mut featured_hits : Int
  mut offbanner_hits : Int
}

fn PityEngine::new(
  base_rate : Double,
  soft_start : Int,
  soft_slope : Double,
  hard_limit : Int
) -> PityEngine {
  {
    base_rate,
    soft_start,
    soft_slope,
    hard_limit,
    pity_counter: 0,
    guaranteed_featured: false,
    max_drought: 0,
    total_draws: 0,
    mythic_hits: 0,
    featured_hits: 0,
    offbanner_hits: 0,
  }
}

// Returns outcome code:
//   0 = featured mythic, 1 = off-banner mythic, 2+ = regular drop slot from alias table
fn PityEngine::roll(
  self : PityEngine,
  regular_table : AliasTable,
  rng : Ref[UInt64]
) -> Int {
  self.total_draws += 1
  let next_pity = self.pity_counter + 1
  let prob = if next_pity >= self.hard_limit {
    1.0
  } else if next_pity >= self.soft_start {
    let boosted = self.base_rate + (next_pity - self.soft_start + 1).to_double() * self.soft_slope
    if boosted > 1.0 { 1.0 } else { boosted }
  } else {
    self.base_rate
  }

  let u = next_f64(rng)
  if u < prob {
    if next_pity > self.max_drought {
      self.max_drought = next_pity
    }
    self.pity_counter = 0
    self.mythic_hits += 1
    if self.guaranteed_featured || next_f64(rng) < 0.5 {
      self.guaranteed_featured = false
      self.featured_hits += 1
      0
    } else {
      self.guaranteed_featured = true
      self.offbanner_hits += 1
      1
    }
  } else {
    self.pity_counter = next_pity
    2 + regular_table.sample(rng)
  }
}
