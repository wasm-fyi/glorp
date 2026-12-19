fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn quant_f64(v : Double) -> UInt64 {
  let s = v * 10000.0
  let q = if s >= 0.0 { (s + 0.5).to_int64() } else { (s - 0.5).to_int64() }
  q.reinterpret_as_uint64()
}

fn xorshift64(s : UInt64) -> UInt64 {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 7)
  x = x ^ (x << 17)
  x
}

fn make_primer(seed : UInt64, len : Int, gc_bias_pct : Int) -> Array[Int] {
  let seq : Array[Int] = Array::make(len, 0)
  let mut rng = seed
  for i = 0; i < len; i = i + 1 {
    rng = xorshift64(rng)
    let is_gc = (rng % 100UL).to_int() < gc_bias_pct
    let bit = ((rng >> 8) & 1UL).to_int()
    seq[i] = if is_gc {
      if bit == 0 { 1 } else { 2 }
    } else {
      if bit == 0 { 0 } else { 3 }
    }
  }
  seq
}

pub fn benchmark() -> UInt64 {
  // 1. Canonical biochemical sanity checks:
  // (a) Designed stem-loop hairpin primer: 5'-GCGCGC AAAA GCGCGC-3' (16mer)
  let hp_primer : Array[Int] = [2, 1, 2, 1, 2, 1, 0, 0, 0, 0, 2, 1, 2, 1, 2, 1]
  let hp_res = eval_primer(hp_primer)
  if hp_res.hairpin_dg > -3.5 {
    return 0xDEAD0001UL
  }

  // (b) 3' self-complementary palindromic primer-dimer risk: 5'-ATGCTAGCTAAGCTAGCTAG-3'
  let dimer_primer : Array[Int] = [0, 3, 2, 1, 3, 0, 2, 1, 3, 0, 0, 2, 1, 3, 0, 2, 1, 3, 0, 2]
  let dim_res = eval_primer(dimer_primer)
  if dim_res.self_dimer_dg > -4.0 {
    return 0xDEAD0002UL
  }

  // (c) GC-rich 24-mer must have higher Tm than AT-rich 18-mer
  let gc_24 = make_primer(0x1111_2222_3333_4444UL, 24, 70)
  let at_18 = make_primer(0x5555_6666_7777_8888UL, 18, 25)
  let gc_res = eval_primer(gc_24)
  let at_res = eval_primer(at_18)
  if gc_res.tm_celsius <= at_res.tm_celsius + 8.0 {
    return 0xDEAD0003UL
  }

  // 2. Evaluate 48 candidate PCR primer pairs across varying lengths & GC compositions
  let mut h = 14695981039346656037UL
  let mut optimal_pairs = 0
  let mut best_penalty = 1.0e9

  for idx = 0; idx < 48; idx = idx + 1 {
    let f_len = 18 + (idx % 9)
    let r_len = 19 + ((idx * 3) % 8)
    let gc_pct = 35 + ((idx * 7) % 35)
    let s1 = 0x5052_494D_0000_0000UL + (idx.to_uint64() + 1UL) * 0x9E3779B97F4A7C15UL
    let s2 = 0x5245_5653_0000_0000UL + (idx.to_uint64() + 1UL) * 0xBF58476D1CE4E5B9UL

    let fwd = make_primer(s1, f_len, gc_pct)
    let rev = make_primer(s2, r_len, gc_pct + ((idx % 3) - 1) * 4)
    let pair = eval_primer_pair(fwd, rev)

    if pair.penalty_score < 6.0 {
      optimal_pairs = optimal_pairs + 1
    }
    if pair.penalty_score < best_penalty {
      best_penalty = pair.penalty_score
    }

    h = fnv1a_u64(h, quant_f64(pair.fwd.tm_celsius))
    h = fnv1a_u64(h, quant_f64(pair.rev.tm_celsius))
    h = fnv1a_u64(h, quant_f64(pair.fwd.hairpin_dg))
    h = fnv1a_u64(h, quant_f64(pair.rev.hairpin_dg))
    h = fnv1a_u64(h, quant_f64(pair.fwd.end3_dimer_dg))
    h = fnv1a_u64(h, quant_f64(pair.hetero_dimer_dg))
    h = fnv1a_u64(h, quant_f64(pair.hetero_end3_dg))
    h = fnv1a_u64(h, quant_f64(pair.penalty_score))
  }

  h = fnv1a_u64(h, optimal_pairs.to_uint64())
  h = fnv1a_u64(h, quant_f64(best_penalty))
  h
}
