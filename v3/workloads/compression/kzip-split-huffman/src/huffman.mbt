// WasmGC Length-Limited Huffman Tree Builder & RFC 1951 Dynamic Block Bit-Cost Estimator

pub let cl_order : Array[Int] = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
]

pub enum HTNode {
  Leaf(Int, Int) // freq, sym
  Branch(Int, HTNode, HTNode) // freq, left, right
}

priv struct HeapItem {
  freq : Int
  sym : Int
  node : HTNode
}

impl Eq for HeapItem with equal(self, other) -> Bool {
  self.freq == other.freq && self.sym == other.sym
}

impl Compare for HeapItem with compare(self, other) -> Int {
  // Min-heap over PriorityQueue (which is max-heap)
  if self.freq < other.freq {
    1
  } else if self.freq > other.freq {
    -1
  } else if self.sym < other.sym {
    1
  } else if self.sym > other.sym {
    -1
  } else {
    0
  }
}

fn assign_depths(node : HTNode, depth : Int, lengths : Array[Int]) -> Unit {
  match node {
    Leaf(_, sym) => lengths[sym] = if depth == 0 { 1 } else { depth }
    Branch(_, left, right) => {
      assign_depths(left, depth + 1, lengths)
      assign_depths(right, depth + 1, lengths)
    }
  }
}

/// Computes canonical length-limited Huffman bit-lengths (<= max_bits) via WasmGC tree + Kraft redistribution
pub fn build_limited_code_lengths(
  freqs : Array[Int],
  num_syms : Int,
  max_bits : Int,
) -> Array[Int] {
  let lengths = Array::make(num_syms, 0)
  let pq : @priority_queue.PriorityQueue[HeapItem] = @priority_queue.PriorityQueue::from_array([])
  let mut active = 0
  let mut only_sym = 0
  for s = 0; s < num_syms; s = s + 1 {
    if freqs[s] > 0 {
      pq.push({ freq: freqs[s], sym: s, node: Leaf(freqs[s], s) })
      active = active + 1
      only_sym = s
    }
  }
  if active == 0 {
    return lengths
  }
  if active == 1 {
    lengths[only_sym] = 1
    return lengths
  }

  let mut next_id = num_syms
  while pq.length() > 1 {
    let a = pq.pop().unwrap()
    let b = pq.pop().unwrap()
    let f = a.freq + b.freq
    let node = Branch(f, a.node, b.node)
    pq.push({ freq: f, sym: next_id, node })
    next_id = next_id + 1
  }
  let root = pq.pop().unwrap().node
  assign_depths(root, 0, lengths)

  // Enforce max_bits via Kraft-sum balancing if any length exceeds max_bits
  let mut overflow = false
  for s = 0; s < num_syms; s = s + 1 {
    if lengths[s] > max_bits {
      lengths[s] = max_bits
      overflow = true
    }
  }
  if overflow {
    let kraft_target = 1 << max_bits
    let mut kraft = 0
    for s = 0; s < num_syms; s = s + 1 {
      if lengths[s] > 0 {
        kraft = kraft + (1 << (max_bits - lengths[s]))
      }
    }
    // Reduce Kraft sum by lengthening shortest/lowest-freq codes until kraft <= kraft_target
    while kraft > kraft_target {
      let mut best_s = -1
      let mut best_f = 1 << 30
      for s = 0; s < num_syms; s = s + 1 {
        let l = lengths[s]
        if l > 0 && l < max_bits && freqs[s] < best_f {
          best_f = freqs[s]
          best_s = s
        }
      }
      if best_s < 0 {
        break
      }
      let old_l = lengths[best_s]
      lengths[best_s] = old_l + 1
      kraft = kraft - (1 << (max_bits - (old_l + 1)))
    }
    // Tighten unused Kraft slack by shortening highest-freq codes if beneficial
    while kraft < kraft_target {
      let slack = kraft_target - kraft
      let mut best_s = -1
      let mut best_f = -1
      for s = 0; s < num_syms; s = s + 1 {
        let l = lengths[s]
        if l > 1 {
          let delta = 1 << (max_bits - l)
          if delta <= slack && freqs[s] > best_f {
            best_f = freqs[s]
            best_s = s
          }
        }
      }
      if best_s < 0 {
        break
      }
      let old_l = lengths[best_s]
      lengths[best_s] = old_l - 1
      kraft = kraft + (1 << (max_bits - old_l))
    }
  }
  lengths
}

pub struct RleClResult {
  hlit : Int
  hdist : Int
  hclen : Int
  cl_lengths : Array[Int]
  rle_syms : Array[Int]
  rle_ebits : Array[Int]
  rle_evals : Array[Int]
  header_bits : Int
}

pub fn rle_encode_code_lengths(
  ll_lens : Array[Int],
  d_lens : Array[Int],
) -> RleClResult {
  let mut hlit = 286
  while hlit > 257 && ll_lens[hlit - 1] == 0 {
    hlit = hlit - 1
  }
  let mut hdist = 30
  while hdist > 1 && d_lens[hdist - 1] == 0 {
    hdist = hdist - 1
  }
  // Ensure at least one distance code has non-zero length if all zero (set dist 0 len=1)
  let d_lens_adj = Array::make(hdist, 0)
  let mut any_d = false
  for i = 0; i < hdist; i = i + 1 {
    d_lens_adj[i] = d_lens[i]
    if d_lens[i] > 0 { any_d = true }
  }
  if !any_d {
    d_lens_adj[0] = 1
  }

  let combined = Array::make(hlit + hdist, 0)
  for i = 0; i < hlit; i = i + 1 { combined[i] = ll_lens[i] }
  for i = 0; i < hdist; i = i + 1 { combined[hlit + i] = d_lens_adj[i] }

  let rle_syms : Array[Int] = Array(capacity=hlit + hdist)
  let rle_ebits : Array[Int] = Array(capacity=hlit + hdist)
  let rle_evals : Array[Int] = Array(capacity=hlit + hdist)
  let cl_freqs = Array::make(19, 0)

  let total = combined.length()
  let mut i = 0
  while i < total {
    let v = combined[i]
    let mut run = 1
    while i + run < total && combined[i + run] == v {
      run = run + 1
    }
    if v == 0 {
      if run >= 3 {
        let mut rem = run
        while rem >= 3 {
          if rem >= 11 {
            let take = if rem > 138 { 138 } else { rem }
            rle_syms.push(18)
            rle_ebits.push(7)
            rle_evals.push(take - 11)
            cl_freqs[18] = cl_freqs[18] + 1
            rem = rem - take
          } else {
            let take = if rem > 10 { 10 } else { rem }
            rle_syms.push(17)
            rle_ebits.push(3)
            rle_evals.push(take - 3)
            cl_freqs[17] = cl_freqs[17] + 1
            rem = rem - take
          }
        }
        while rem > 0 {
          rle_syms.push(0)
          rle_ebits.push(0)
          rle_evals.push(0)
          cl_freqs[0] = cl_freqs[0] + 1
          rem = rem - 1
        }
        i = i + run
      } else {
        rle_syms.push(0)
        rle_ebits.push(0)
        rle_evals.push(0)
        cl_freqs[0] = cl_freqs[0] + 1
        i = i + 1
      }
    } else {
      rle_syms.push(v)
      rle_ebits.push(0)
      rle_evals.push(0)
      cl_freqs[v] = cl_freqs[v] + 1
      let mut rem = run - 1
      while rem >= 3 {
        let take = if rem > 6 { 6 } else { rem }
        rle_syms.push(16)
        rle_ebits.push(2)
        rle_evals.push(take - 3)
        cl_freqs[16] = cl_freqs[16] + 1
        rem = rem - take
      }
      while rem > 0 {
        rle_syms.push(v)
        rle_ebits.push(0)
        rle_evals.push(0)
        cl_freqs[v] = cl_freqs[v] + 1
        rem = rem - 1
      }
      i = i + run
    }
  }

  let cl_lengths = build_limited_code_lengths(cl_freqs, 19, 7)
  let mut hclen = 19
  while hclen > 4 && cl_lengths[cl_order[hclen - 1]] == 0 {
    hclen = hclen - 1
  }

  // Exact RFC 1951 block header bits: 3 (BFINAL+BTYPE) + 5+5+4 (HLIT/HDIST/HCLEN) + 3*HCLEN + RLE tree bits
  let mut bits = 3 + 14 + 3 * hclen
  for k = 0; k < rle_syms.length(); k = k + 1 {
    bits = bits + cl_lengths[rle_syms[k]] + rle_ebits[k]
  }
  { hlit, hdist, hclen, cl_lengths, rle_syms, rle_ebits, rle_evals, header_bits: bits }
}

/// Estimates exact RFC 1951 dynamic-Huffman block bit cost for given frequencies + extra bits
pub fn estimate_block_bits(
  ll_freqs : Array[Int],
  d_freqs : Array[Int],
  extra_bits : Int,
) -> Int {
  // Include EOB symbol 256
  let ll_copy = Array::make(286, 0)
  for i = 0; i < 286; i = i + 1 { ll_copy[i] = ll_freqs[i] }
  ll_copy[256] = ll_copy[256] + 1

  let ll_lens = build_limited_code_lengths(ll_copy, 286, 15)
  let d_lens = build_limited_code_lengths(d_freqs, 30, 15)
  let rle = rle_encode_code_lengths(ll_lens, d_lens)

  let mut payload_bits = extra_bits
  for s = 0; s < 286; s = s + 1 {
    if ll_copy[s] > 0 {
      payload_bits = payload_bits + ll_copy[s] * ll_lens[s]
    }
  }
  for d = 0; d < 30; d = d + 1 {
    if d_freqs[d] > 0 {
      payload_bits = payload_bits + d_freqs[d] * d_lens[d]
    }
  }
  rle.header_bits + payload_bits
}
