// ============================================================================
// Viterbi Lattice DP Decoder, Subword Regularization & EM Marginal E-Step
// ============================================================================

pub struct Rng {
  mut state : UInt64
}

pub fn Rng::new(seed : UInt64) -> Rng {
  { state: seed }
}

pub fn Rng::next_u64(self : Rng) -> UInt64 {
  self.state = self.state + 0x9E3779B97F4A7C15UL
  let mut z = self.state
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

pub fn Rng::next_unit(self : Rng) -> Double {
  (self.next_u64() >> 11).to_double() / 9007199254740992.0
}

fn log_sum_exp(a : Double, b : Double) -> Double {
  if a <= -1.0e20 {
    return b
  }
  if b <= -1.0e20 {
    return a
  }
  if a > b {
    a + @math.ln(1.0 + @math.exp(b - a))
  } else {
    b + @math.ln(1.0 + @math.exp(a - b))
  }
}

/// Computes maximum-likelihood SentencePiece Unigram segmentation via forward Viterbi DP.
/// Returns `(token_ids, total_logprob)`.
pub fn viterbi_encode(dat : DoubleArrayTrie, bytes : Array[Int]) -> (Array[Int], Double) {
  let n = bytes.length()
  let neg_inf = -1.0e30
  let best_score = Array::make(n + 1, neg_inf)
  let back_start = Array::make(n + 1, -1)
  let back_id = Array::make(n + 1, -1)
  best_score[0] = 0.0

  let matches : Array[(Int, Int)] = []
  for i = 0; i < n; i = i + 1 {
    let cur = best_score[i]
    if cur <= -1.0e20 {
      continue
    }
    dat_common_prefix_search(dat, bytes, i, matches)
    for k = 0; k < matches.length(); k = k + 1 {
      let (end_pos, tid) = matches[k]
      let cand = cur + dat.vocab[tid].score
      if cand > best_score[end_pos] {
        best_score[end_pos] = cand
        back_start[end_pos] = i
        back_id[end_pos] = tid
      }
    }
    // Byte-fallback safety net guarantees full reachability for arbitrary UTF-8
    if matches.length() == 0 {
      let b = bytes[i] & 0xFF
      let cand = cur + dat.vocab[b].score
      if cand > best_score[i + 1] {
        best_score[i + 1] = cand
        back_start[i + 1] = i
        back_id[i + 1] = b
      }
    }
  }

  let rev_ids : Array[Int] = []
  let mut pos = n
  while pos > 0 {
    let tid = back_id[pos]
    let prev = back_start[pos]
    if tid < 0 || prev < 0 {
      abort("Viterbi backpointer broken")
    }
    rev_ids.push(tid)
    pos = prev
  }

  let ids : Array[Int] = []
  let mut idx = rev_ids.length() - 1
  while idx >= 0 {
    ids.push(rev_ids[idx])
    idx = idx - 1
  }
  (ids, best_score[n])
}

pub fn decode_ids_to_bytes(dat : DoubleArrayTrie, ids : Array[Int]) -> Array[Int] {
  let out : Array[Int] = []
  for i = 0; i < ids.length(); i = i + 1 {
    let piece = dat.vocab[ids[i]].bytes
    for j = 0; j < piece.length(); j = j + 1 {
      out.push(piece[j])
    }
  }
  out
}

/// Forward-Filtering Backward-Sampling (FFBS) subword regularization (Kudo 2018).
pub fn sample_subword_ffbs(
  dat : DoubleArrayTrie,
  bytes : Array[Int],
  alpha : Double,
  rng : Rng,
) -> Array[Int] {
  let n = bytes.length()
  let neg_inf = -1.0e30
  let log_z = Array::make(n + 1, neg_inf)
  let incoming : Array[Array[(Int, Int, Double)]] = []
  for _i = 0; _i <= n; _i = _i + 1 {
    incoming.push([])
  }
  log_z[0] = 0.0

  let matches : Array[(Int, Int)] = []
  for i = 0; i < n; i = i + 1 {
    if log_z[i] <= -1.0e20 {
      continue
    }
    dat_common_prefix_search(dat, bytes, i, matches)
    for k = 0; k < matches.length(); k = k + 1 {
      let (end_pos, tid) = matches[k]
      let edge_score = alpha * dat.vocab[tid].score
      let cand = log_z[i] + edge_score
      log_z[end_pos] = log_sum_exp(log_z[end_pos], cand)
      incoming[end_pos].push((i, tid, cand))
    }
  }

  let rev_ids : Array[Int] = []
  let mut pos = n
  while pos > 0 {
    let edges = incoming[pos]
    let total_lse = log_z[pos]
    let u = rng.next_unit()
    let mut cum = 0.0
    let mut chosen_prev = edges[0].0
    let mut chosen_tid = edges[0].1
    for k = 0; k < edges.length(); k = k + 1 {
      let (prev_pos, tid, log_w) = edges[k]
      let p = @math.exp(log_w - total_lse)
      cum = cum + p
      if u <= cum || k == edges.length() - 1 {
        chosen_prev = prev_pos
        chosen_tid = tid
        break
      }
    }
    rev_ids.push(chosen_tid)
    pos = chosen_prev
  }

  let ids : Array[Int] = []
  let mut idx = rev_ids.length() - 1
  while idx >= 0 {
    ids.push(rev_ids[idx])
    idx = idx - 1
  }
  ids
}

/// Forward-Backward EM E-step accumulating expected token counts across a sentence.
pub fn em_accumulate_expected_counts(
  dat : DoubleArrayTrie,
  bytes : Array[Int],
  expected_counts : Array[Double],
) -> Double {
  let n = bytes.length()
  let neg_inf = -1.0e30
  let alpha = Array::make(n + 1, neg_inf)
  let beta = Array::make(n + 1, neg_inf)
  let all_edges : Array[Array[(Int, Int)]] = []
  for _i = 0; _i < n; _i = _i + 1 {
    all_edges.push([])
  }

  alpha[0] = 0.0
  let matches : Array[(Int, Int)] = []
  for i = 0; i < n; i = i + 1 {
    dat_common_prefix_search(dat, bytes, i, matches)
    for k = 0; k < matches.length(); k = k + 1 {
      let (end_pos, tid) = matches[k]
      all_edges[i].push((end_pos, tid))
      if alpha[i] > -1.0e20 {
        alpha[end_pos] = log_sum_exp(alpha[end_pos], alpha[i] + dat.vocab[tid].score)
      }
    }
  }

  let z = alpha[n]
  beta[n] = 0.0
  let mut i = n - 1
  while i >= 0 {
    let edges = all_edges[i]
    for k = 0; k < edges.length(); k = k + 1 {
      let (end_pos, tid) = edges[k]
      if beta[end_pos] > -1.0e20 {
        beta[i] = log_sum_exp(beta[i], dat.vocab[tid].score + beta[end_pos])
      }
    }
    i = i - 1
  }

  for pos = 0; pos < n; pos = pos + 1 {
    if alpha[pos] <= -1.0e20 {
      continue
    }
    let edges = all_edges[pos]
    for k = 0; k < edges.length(); k = k + 1 {
      let (end_pos, tid) = edges[k]
      if beta[end_pos] > -1.0e20 {
        let log_occ = alpha[pos] + dat.vocab[tid].score + beta[end_pos] - z
        expected_counts[tid] = expected_counts[tid] + @math.exp(log_occ)
      }
    }
  }
  z
}
