pub struct AliasTable {
  m : Int
  prob : FixedArray[Double]
  alias_idx : FixedArray[Int]
}

fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

/// Constructs Vose's O(m) Walker alias table from non-negative weights (e.g. ||a_i||_2^2).
pub fn build_alias_table(weights : FixedArray[Double], m : Int) -> AliasTable {
  let prob = FixedArray::make(m, 1.0)
  let alias_idx = FixedArray::make(m, 0)
  let scaled = FixedArray::make(m, 0.0)
  let small = FixedArray::make(m, 0)
  let large = FixedArray::make(m, 0)

  let mut sum = 0.0
  for i = 0; i < m; i = i + 1 {
    sum = sum + weights[i]
  }
  let inv_mean = if sum > 1.0e-30 { m.to_double() / sum } else { 1.0 }

  let mut n_small = 0
  let mut n_large = 0
  for i = 0; i < m; i = i + 1 {
    let p = weights[i] * inv_mean
    scaled[i] = p
    if p < 1.0 {
      small[n_small] = i
      n_small = n_small + 1
    } else {
      large[n_large] = i
      n_large = n_large + 1
    }
  }

  while n_small > 0 && n_large > 0 {
    n_small = n_small - 1
    let l = small[n_small]
    n_large = n_large - 1
    let g = large[n_large]

    prob[l] = scaled[l]
    alias_idx[l] = g
    scaled[g] = (scaled[g] + scaled[l]) - 1.0
    if scaled[g] < 1.0 {
      small[n_small] = g
      n_small = n_small + 1
    } else {
      large[n_large] = g
      n_large = n_large + 1
    }
  }

  while n_large > 0 {
    n_large = n_large - 1
    let g = large[n_large]
    prob[g] = 1.0
    alias_idx[g] = g
  }
  while n_small > 0 {
    n_small = n_small - 1
    let l = small[n_small]
    prob[l] = 1.0
    alias_idx[l] = l
  }

  { m, prob, alias_idx }
}

/// Samples a row index in O(1) proportional to row weights using Vose alias table.
pub fn sample_alias(tbl : AliasTable, rng : UInt64) -> (Int, UInt64) {
  let s1 = xorshift64(rng)
  let s2 = xorshift64(s1)
  let col = (s1 % tbl.m.to_uint64()).to_int()
  // Map upper 53 bits to uniform [0, 1)
  let u = (s2 >> 11).to_double() * (1.0 / 9007199254740992.0)
  let idx = if u < tbl.prob[col] { col } else { tbl.alias_idx[col] }
  (idx, s2)
}
