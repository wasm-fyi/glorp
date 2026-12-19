// ============================================================================
// Benchmark Suite: RLE Wavelet Matrix Rank / Select / Quantile / Top-K
// ============================================================================

fn splitmix(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9e3779b97f4a7c15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

// Piecewise-smooth clustered sequence (strong run-length compressibility)
fn gen_clustered_sequence(n : Int, sigma : Int) -> Array[Int] {
  let mask = (1 << sigma) - 1
  let seq : Array[Int] = Array::make(n, 0)
  let rng : Ref[UInt64] = { val: 0x243f6a8885a308d3UL }
  let mut i = 0
  while i < n {
    let r = splitmix(rng)
    let val = (r & mask.to_uint64()).to_int()
    let run = 4 + ((r >> 16) % 29UL).to_int()
    let mut k = 0
    while k < run && i < n {
      seq[i] = val
      i = i + 1
      k = k + 1
    }
  }
  seq
}

// Zipfian heavy-hitter sequence with local bursts
fn gen_zipf_burst_sequence(n : Int, sigma : Int) -> Array[Int] {
  let mask = (1 << sigma) - 1
  let seq : Array[Int] = Array::make(n, 0)
  let rng : Ref[UInt64] = { val: 0xdeadbeef1337c0deUL }
  for i = 0; i < n; i = i + 1 {
    let r = splitmix(rng)
    // Skewed index via square of uniform
    let u = (r & 0xffffUL).to_int()
    let skewed = ((u * u) >> 22) & mask
    // Sticky repeat 65% of the time
    if i > 0 && ((r >> 20) % 100UL) < 65UL {
      seq[i] = seq[i - 1]
    } else {
      seq[i] = skewed
    }
  }
  seq
}

// Quantized multi-tone wave signal
fn gen_wave_sequence(n : Int, sigma : Int) -> Array[Int] {
  let max_v = (1 << sigma) - 1
  let seq : Array[Int] = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let phase = (i * 13) & 255
    let tri = if phase < 128 { phase } else { 255 - phase }
    let coarse = (i / 11) & 15
    let v = (tri * 6 + coarse * 17) & max_v
    seq[i] = v
  }
  seq
}

fn verify_and_query(seq : Array[Int], sigma : Int, h_in : UInt64) -> UInt64 {
  let wm = WaveletMatrix::build(seq, sigma)
  let n = seq.length()
  let mut h = fnv1a_u64(h_in, wm.total_runs.to_uint64())

  // 1. Sampled access + rank + select round-trip invariants
  let counts : @hashmap.HashMap[Int, Int] = @hashmap.HashMap([])
  for i = 0; i < n; i = i + 1 {
    let c = seq[i]
    let occ = match counts.get(c) {
      Some(v) => v
      None => 0
    }
    if (i & 31) == 0 {
      let got = wm.access(i)
      if got != c {
        return 0xBAD00001UL | i.to_uint64()
      }
      let rk = wm.rank(c, i + 1)
      if rk != occ + 1 {
        return 0xBAD00002UL | i.to_uint64()
      }
      let sel = wm.select(c, occ)
      if sel != i {
        return 0xBAD00003UL | i.to_uint64()
      }
      h = fnv1a_u64(h, (got ^ rk ^ sel).to_uint64())
    }
    counts.set(c, occ + 1)
  }

  // 2. Range quantile, range_freq_lt, and top_k queries across 32 windows
  let rng : Ref[UInt64] = { val: 0x9e3779b97f4a7c15UL ^ n.to_uint64() }
  for q = 0; q < 32; q = q + 1 {
    let r1 = (splitmix(rng) % (n - 64).to_uint64()).to_int()
    let len = 32 + (splitmix(rng) % (n - r1 - 32).to_uint64()).to_int()
    let l = r1
    let r = r1 + len
    let (q0, f0) = wm.quantile(l, r, 0)
    let (qm, fm) = wm.quantile(l, r, len / 2)
    let (q1, f1) = wm.quantile(l, r, len - 1)
    if q0 > qm || qm > q1 {
      return 0xBAD00004UL | q.to_uint64()
    }
    let rf_lo = wm.range_freq_lt(l, r, qm)
    let rf_hi = wm.range_freq_lt(l, r, qm + 1)
    if rf_hi - rf_lo != fm {
      return 0xBAD00005UL | q.to_uint64()
    }
    h = fnv1a_u64(h, (q0 + qm * 3 + q1 * 7 + f0 + fm + f1 + rf_lo + rf_hi).to_uint64())

    let tk = wm.top_k(l, r, 4)
    for t = 0; t < tk.length(); t = t + 1 {
      let (sym, cnt) = tk[t]
      h = fnv1a_u64(h, (sym * 131 + cnt).to_uint64())
    }
  }
  h
}

pub fn benchmark() -> UInt64 {
  let s1 = gen_clustered_sequence(3200, 10)
  let s2 = gen_zipf_burst_sequence(3200, 10)
  let s3 = gen_wave_sequence(2800, 11)

  let mut h = 14695981039346656037UL
  h = verify_and_query(s1, 10, h)
  h = verify_and_query(s2, 10, h)
  h = verify_and_query(s3, 11, h)
  h
}
