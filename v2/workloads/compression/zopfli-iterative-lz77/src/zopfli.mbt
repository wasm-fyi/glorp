/// Zopfli iterative cost-model shortest-path LZ77 optimizer:
/// 1. Sliding-window 3-byte hash-chain match finder tracking sublen[3..258]
/// 2. CostModel holding per-symbol bit costs refined across iterations
/// 3. Forward Bellman-Ford / shortest-path DP over all sub-matches

const HASH_SIZE : Int = 16384
const HASH_MASK : Int = 16383
const WINDOW_SIZE : Int = 32768
const MAX_MATCH : Int = 258
const MIN_MATCH : Int = 3
const MAX_CHAIN : Int = 64

pub struct HashWindow {
  head : FixedArray[Int]
  prev : FixedArray[Int]
}

pub fn HashWindow::new(n : Int) -> HashWindow {
  { head: FixedArray::make(HASH_SIZE, -1), prev: FixedArray::make(n, -1) }
}

fn hash3(data : FixedArray[Int], pos : Int) -> Int {
  let b0 = data[pos] & 0xFF
  let b1 = data[pos + 1] & 0xFF
  let b2 = data[pos + 2] & 0xFF
  ((b0 << 10) ^ (b1 << 5) ^ b2) & HASH_MASK
}

fn HashWindow::build_chains(self : HashWindow, data : FixedArray[Int], n : Int) -> Unit {
  for i = 0; i < HASH_SIZE; i = i + 1 {
    self.head[i] = -1
  }
  for i = 0; i < n; i = i + 1 {
    self.prev[i] = -1
  }
  for i = 0; i + 2 < n; i = i + 1 {
    let h = hash3(data, i)
    self.prev[i] = self.head[h]
    self.head[h] = i
  }
}

/// Find longest match at `pos` using precomputed backward hash chain, populating
/// `sublen[l]` with the smallest distance achieving match length `l`.
fn find_sublen_matches(
  hw : HashWindow,
  data : FixedArray[Int],
  pos : Int,
  n : Int,
  sublen : FixedArray[Int],
) -> Int {
  if pos + MIN_MATCH > n {
    return 0
  }
  let limit = if n - pos > MAX_MATCH { MAX_MATCH } else { n - pos }
  let min_pos = if pos > WINDOW_SIZE { pos - WINDOW_SIZE } else { 0 }

  let mut best_len = 0
  // Walk backward from prev[pos] (since head[h] may be > pos)
  let mut cur = hw.prev[pos]
  let mut chain = 0
  while cur >= min_pos && chain < MAX_CHAIN {
    if data[cur + best_len] == data[pos + best_len] && data[cur] == data[pos] {
      let mut mlen = 0
      while mlen < limit && data[cur + mlen] == data[pos + mlen] {
        mlen = mlen + 1
      }
      if mlen > best_len {
        let dist = pos - cur
        for l = best_len + 1; l <= mlen; l = l + 1 {
          if l >= MIN_MATCH {
            sublen[l] = dist
          }
        }
        best_len = mlen
        if best_len == limit {
          break
        }
      }
    }
    cur = hw.prev[cur]
    chain = chain + 1
  }
  best_len
}

pub struct CostModel {
  ll_costs : FixedArray[Double]
  d_costs : FixedArray[Double]
}

pub fn CostModel::new_fixed() -> CostModel {
  let ll_costs = FixedArray::make(286, 8.0)
  let d_costs = FixedArray::make(30, 5.0)
  // Fixed Deflate bit-cost priors
  for i = 0; i < 144; i = i + 1 {
    ll_costs[i] = 8.0
  }
  for i = 144; i < 256; i = i + 1 {
    ll_costs[i] = 9.0
  }
  ll_costs[256] = 7.0
  for i = 257; i < 280; i = i + 1 {
    ll_costs[i] = 7.0
  }
  for i = 280; i < 286; i = i + 1 {
    ll_costs[i] = 8.0
  }
  for i = 0; i < 30; i = i + 1 {
    d_costs[i] = 5.0
  }
  { ll_costs, d_costs }
}

fn approx_log2(x_in : Double) -> Double {
  if x_in <= 0.0 {
    return 0.0
  }
  // Range reduce x = m * 2^e with m in [1, 2) via bit manipulation
  let bits = x_in.reinterpret_as_uint64()
  let e = (((bits >> 52) & 0x7FFUL).to_int()) - 1023
  let mant_bits = (bits & 0x000FFFFFFFFFFFFFUL) | (1023UL << 52)
  let m = mant_bits.reinterpret_as_double()
  // Pade/Chebyshev log2(m) on [1, 2): let y = (m - 1) / (m + 1)
  let y = (m - 1.0) / (m + 1.0)
  let y2 = y * y
  let ln_m = 2.0 * y * (1.0 + y2 * (0.3333333333333333 + y2 * (0.2 + y2 * 0.14285714285714285)))
  e.to_double() + ln_m * 1.4426950408889634
}

fn CostModel::update_from_tokens(
  self : CostModel,
  tok_lit_len : FixedArray[Int],
  tok_dist : FixedArray[Int],
  tok_count : Int,
) -> Int {
  let ll_freqs = FixedArray::make(286, 0)
  let d_freqs = FixedArray::make(30, 0)
  let mut ll_sum = 1
  let mut d_sum = 0
  ll_freqs[256] = 1

  for i = 0; i < tok_count; i = i + 1 {
    let d = tok_dist[i]
    let v = tok_lit_len[i]
    if d == 0 {
      ll_freqs[v] = ll_freqs[v] + 1
      ll_sum = ll_sum + 1
    } else {
      let ls = get_length_symbol(v)
      let ds = get_dist_symbol(d)
      ll_freqs[ls] = ll_freqs[ls] + 1
      ll_sum = ll_sum + 1
      d_freqs[ds] = d_freqs[ds] + 1
      d_sum = d_sum + 1
    }
  }

  let log2_ll = approx_log2(ll_sum.to_double())
  let mut cost_sig = 0
  for s = 0; s < 286; s = s + 1 {
    if ll_freqs[s] == 0 {
      self.ll_costs[s] = log2_ll + 2.0
    } else {
      let c = log2_ll - approx_log2(ll_freqs[s].to_double())
      self.ll_costs[s] = if c < 1.0 { 1.0 } else { c }
    }
    cost_sig = cost_sig + (self.ll_costs[s] * 16.0).to_int()
  }

  let d_total = if d_sum > 0 { d_sum } else { 1 }
  let log2_d = approx_log2(d_total.to_double())
  for s = 0; s < 30; s = s + 1 {
    if d_freqs[s] == 0 {
      self.d_costs[s] = log2_d + 2.0
    } else {
      let c = log2_d - approx_log2(d_freqs[s].to_double())
      self.d_costs[s] = if c < 1.0 { 1.0 } else { c }
    }
  }
  cost_sig
}

fn match_cost(cm : CostModel, length : Int, dist : Int) -> Double {
  let lsym = get_length_symbol(length)
  let dsym = get_dist_symbol(dist)
  cm.ll_costs[lsym] +
  get_length_extra_bits(length).to_double() +
  cm.d_costs[dsym] +
  get_dist_extra_bits(dist).to_double()
}

/// Forward shortest-path DP (Zopfli Bellman-Ford pass) computing the minimum-cost
/// LZ77 parse under `CostModel`. Returns (tok_count, total_dp_cost_milli_bits).
fn lz77_shortest_path(
  data : FixedArray[Int],
  n : Int,
  hw : HashWindow,
  cm : CostModel,
  tok_lit_len : FixedArray[Int],
  tok_dist : FixedArray[Int],
) -> (Int, Int) {
  let costs = FixedArray::make(n + 1, 1.0e30)
  let best_len_arr = FixedArray::make(n + 1, 0)
  let best_dist_arr = FixedArray::make(n + 1, 0)
  let sublen = FixedArray::make(MAX_MATCH + 1, 0)
  costs[0] = 0.0

  for i = 0; i < n; i = i + 1 {
    let base_cost = costs[i]
    // 1. Literal edge i -> i + 1
    let lit = data[i] & 0xFF
    let lit_c = base_cost + cm.ll_costs[lit]
    if lit_c < costs[i + 1] {
      costs[i + 1] = lit_c
      best_len_arr[i + 1] = 1
      best_dist_arr[i + 1] = 0
    }

    // 2. Match edges i -> i + l for all lengths 3..max_l
    let max_l = find_sublen_matches(hw, data, i, n, sublen)
    for l = MIN_MATCH; l <= max_l; l = l + 1 {
      let c = base_cost + match_cost(cm, l, sublen[l])
      if c < costs[i + l] {
        costs[i + l] = c
        best_len_arr[i + l] = l
        best_dist_arr[i + l] = sublen[l]
      }
    }
  }

  // Backtrack shortest path from n to 0
  let rev_ll = FixedArray::make(n, 0)
  let rev_dist = FixedArray::make(n, 0)
  let mut rev_cnt = 0
  let mut pos = n
  while pos > 0 {
    let l = best_len_arr[pos]
    let d = best_dist_arr[pos]
    if d == 0 {
      rev_ll[rev_cnt] = data[pos - 1] & 0xFF
      rev_dist[rev_cnt] = 0
      pos = pos - 1
    } else {
      rev_ll[rev_cnt] = l
      rev_dist[rev_cnt] = d
      pos = pos - l
    }
    rev_cnt = rev_cnt + 1
  }

  for i = 0; i < rev_cnt; i = i + 1 {
    tok_lit_len[i] = rev_ll[rev_cnt - 1 - i]
    tok_dist[i] = rev_dist[rev_cnt - 1 - i]
  }

  (rev_cnt, (costs[n] * 1000.0).to_int())
}

/// Run `num_iters` Zopfli iterative cost-model refinements and return the
/// smallest dynamic Deflate block produced.
pub fn zopfli_compress_block(
  data : FixedArray[Int],
  n : Int,
  num_iters : Int,
  best_deflate : FixedArray[Int],
) -> (Int, Int, Int) {
  let hw = HashWindow::new(n)
  hw.build_chains(data, n)

  let cm = CostModel::new_fixed()
  let tok_ll = FixedArray::make(n, 0)
  let tok_d = FixedArray::make(n, 0)
  let cand_buf = FixedArray::make(n * 2 + 128, 0)

  let mut best_bits = 1 << 30
  let mut best_bytes = 0
  let mut best_cost_sig = 0

  for _iter = 0; _iter < num_iters; _iter = _iter + 1 {
    let (tok_cnt, dp_cost) = lz77_shortest_path(data, n, hw, cm, tok_ll, tok_d)
    let (c_bytes, c_bits) = encode_deflate_dynamic(tok_ll, tok_d, tok_cnt, cand_buf)
    if c_bits < best_bits {
      best_bits = c_bits
      best_bytes = c_bytes
      for i = 0; i < c_bytes; i = i + 1 {
        best_deflate[i] = cand_buf[i]
      }
    }
    best_cost_sig = best_cost_sig ^ cm.update_from_tokens(tok_ll, tok_d, tok_cnt) ^ dp_cost
  }

  (best_bytes, best_bits, best_cost_sig)
}
