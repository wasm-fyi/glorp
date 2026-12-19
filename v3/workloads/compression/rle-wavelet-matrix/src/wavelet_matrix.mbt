// ============================================================================
// Claude-Navarro Wavelet Matrix over Run-Length Compressed BitVectors
// ============================================================================

priv struct WaveletMatrix {
  n : Int
  sigma : Int
  levels : Array[RleBitVec]
  zeros : Array[Int]
  total_runs : Int
}

fn WaveletMatrix::build(seq : Array[Int], sigma : Int) -> WaveletMatrix {
  let n = seq.length()
  let levels : Array[RleBitVec] = []
  let zeros : Array[Int] = []
  let mut cur = seq.copy()
  let mut total_runs = 0

  for lvl = 0; lvl < sigma; lvl = lvl + 1 {
    let shift = sigma - 1 - lvl
    let bits : Array[Int] = Array::make(n, 0)
    let left : Array[Int] = []
    let right : Array[Int] = []
    for i = 0; i < n; i = i + 1 {
      let v = cur[i]
      let b = (v >> shift) & 1
      bits[i] = b
      if b == 0 {
        left.push(v)
      } else {
        right.push(v)
      }
    }
    let bv = RleBitVec::from_bits(bits)
    total_runs = total_runs + bv.run_lens.length()
    zeros.push(left.length())
    levels.push(bv)

    // Stable concatenation: all 0-bit symbols followed by all 1-bit symbols
    let next : Array[Int] = Array::make(n, 0)
    let z = left.length()
    for i = 0; i < z; i = i + 1 {
      next[i] = left[i]
    }
    for i = 0; i < right.length(); i = i + 1 {
      next[z + i] = right[i]
    }
    cur = next
  }

  { n, sigma, levels, zeros, total_runs }
}

fn WaveletMatrix::access(self : WaveletMatrix, idx : Int) -> Int {
  let mut pos = idx
  let mut val = 0
  for lvl = 0; lvl < self.sigma; lvl = lvl + 1 {
    let bv = self.levels[lvl]
    let b = bv.access(pos)
    val = (val << 1) | b
    if b == 0 {
      pos = bv.rank0(pos)
    } else {
      pos = self.zeros[lvl] + bv.rank1(pos)
    }
  }
  val
}

// Count occurrences of c in [0, end_idx)
fn WaveletMatrix::rank(self : WaveletMatrix, c : Int, end_idx : Int) -> Int {
  let mut l = 0
  let mut r = end_idx
  for lvl = 0; lvl < self.sigma; lvl = lvl + 1 {
    let shift = self.sigma - 1 - lvl
    let b = (c >> shift) & 1
    let bv = self.levels[lvl]
    if b == 0 {
      l = bv.rank0(l)
      r = bv.rank0(r)
    } else {
      l = self.zeros[lvl] + bv.rank1(l)
      r = self.zeros[lvl] + bv.rank1(r)
    }
    if l >= r {
      return 0
    }
  }
  r - l
}

// Find index of k-th occurrence (0-indexed) of symbol c, or -1 if fewer than k+1 occurrences
fn WaveletMatrix::select(self : WaveletMatrix, c : Int, k : Int) -> Int {
  let mut l = 0
  let mut r = self.n
  for lvl = 0; lvl < self.sigma; lvl = lvl + 1 {
    let shift = self.sigma - 1 - lvl
    let b = (c >> shift) & 1
    let bv = self.levels[lvl]
    if b == 0 {
      l = bv.rank0(l)
      r = bv.rank0(r)
    } else {
      l = self.zeros[lvl] + bv.rank1(l)
      r = self.zeros[lvl] + bv.rank1(r)
    }
    if l >= r {
      return -1
    }
  }
  if k < 0 || k >= r - l {
    return -1
  }
  let mut pos = l + k
  for lvl = self.sigma - 1; lvl >= 0; lvl = lvl - 1 {
    let shift = self.sigma - 1 - lvl
    let b = (c >> shift) & 1
    let bv = self.levels[lvl]
    if b == 0 {
      pos = bv.select0(pos)
    } else {
      pos = bv.select1(pos - self.zeros[lvl])
    }
    if pos < 0 {
      return -1
    }
  }
  pos
}

// k-th smallest (0-indexed) in [l, r), returns (symbol, frequency_in_range)
fn WaveletMatrix::quantile(self : WaveletMatrix, l_in : Int, r_in : Int, k_in : Int) -> (Int, Int) {
  let mut l = l_in
  let mut r = r_in
  let mut k = k_in
  let mut val = 0
  for lvl = 0; lvl < self.sigma; lvl = lvl + 1 {
    let bv = self.levels[lvl]
    let z_l = bv.rank0(l)
    let z_r = bv.rank0(r)
    let left_cnt = z_r - z_l
    if k < left_cnt {
      val = val << 1
      l = z_l
      r = z_r
    } else {
      val = (val << 1) | 1
      k = k - left_cnt
      l = self.zeros[lvl] + (l - z_l)
      r = self.zeros[lvl] + (r - z_r)
    }
  }
  (val, r - l)
}

// Count elements < upper in [l_in, r_in)
fn WaveletMatrix::range_freq_lt(self : WaveletMatrix, l_in : Int, r_in : Int, upper : Int) -> Int {
  if upper <= 0 || l_in >= r_in {
    return 0
  }
  if upper >= (1 << self.sigma) {
    return r_in - l_in
  }
  let mut l = l_in
  let mut r = r_in
  let mut cnt = 0
  for lvl = 0; lvl < self.sigma; lvl = lvl + 1 {
    let shift = self.sigma - 1 - lvl
    let bit = (upper >> shift) & 1
    let bv = self.levels[lvl]
    let z_l = bv.rank0(l)
    let z_r = bv.rank0(r)
    if bit == 1 {
      cnt = cnt + (z_r - z_l)
      l = self.zeros[lvl] + (l - z_l)
      r = self.zeros[lvl] + (r - z_r)
    } else {
      l = z_l
      r = z_r
    }
    if l >= r {
      break
    }
  }
  cnt
}
