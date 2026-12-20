// Multi-Symbol rANS (range Asymmetric Numeral Systems) Entropy Coder with O(1) Alias Table

pub const ANS_LOG : Int = 12
pub const ANS_TAB : Int = 4096 // 1 << 12
pub const ANS_L : UInt = 65536U // 1 << 16
pub const MAX_ALPHA : Int = 128

pub struct ANSTable {
  freq : Array[Int]      // normalized frequencies summing to ANS_TAB
  cum : Array[Int]       // cumulative frequency start[sym]
  slot_sym : Array[Int]  // [4096] -> sym for O(1) decode
}

pub fn build_ans_table(raw_counts : Array[Int], alpha : Int) -> ANSTable {
  let freq = Array::make(alpha, 0)
  let mut total = 0
  let mut active = 0
  for i = 0; i < alpha; i = i + 1 {
    if raw_counts[i] > 0 {
      total = total + raw_counts[i]
      active = active + 1
    }
  }
  if total == 0 || active == 0 {
    freq[0] = ANS_TAB
  } else {
    let mut assigned = 0
    let mut max_idx = 0
    let mut max_cnt = -1
    for i = 0; i < alpha; i = i + 1 {
      let c = raw_counts[i]
      if c > 0 {
        let mut f = (c * ANS_TAB) / total
        if f < 1 { f = 1 }
        freq[i] = f
        assigned = assigned + f
        if c > max_cnt {
          max_cnt = c
          max_idx = i
        }
      }
    }
    let diff = ANS_TAB - assigned
    freq[max_idx] = freq[max_idx] + diff
    if freq[max_idx] < 1 {
      // Steal 1 from largest remaining symbols if needed
      let mut need = 1 - freq[max_idx]
      freq[max_idx] = 1
      for i = 0; i < alpha && need > 0; i = i + 1 {
        if i != max_idx && freq[i] > 2 {
          let take = if freq[i] - 1 < need { freq[i] - 1 } else { need }
          freq[i] = freq[i] - take
          need = need - take
        }
      }
    }
  }

  let cum = Array::make(alpha + 1, 0)
  let slot_sym = Array::make(ANS_TAB, 0)
  let mut acc = 0
  for s = 0; s < alpha; s = s + 1 {
    cum[s] = acc
    let f = freq[s]
    for k = 0; k < f; k = k + 1 {
      slot_sym[acc + k] = s
    }
    acc = acc + f
  }
  cum[alpha] = acc
  { freq, cum, slot_sym }
}

pub struct ANSStream {
  bytes : Array[Int] // reversed encoded stream (popped from back on decode)
  final_state : UInt
  extra_words : Array[Int] // raw extra bit values
}

pub fn ans_encode_tokens(
  tokens : Array[Int],
  ctxs : Array[Int],
  extra_vals : Array[Int],
  tables : Array[ANSTable],
) -> ANSStream {
  let bytes : Array[Int] = Array(capacity=tokens.length() + 16)
  let mut state = ANS_L

  // Encode in reverse so decoder reads forward
  for i = tokens.length() - 1; i >= 0; i = i - 1 {
    let tok = tokens[i]
    let tbl = tables[ctxs[i]]
    let f = tbl.freq[tok].reinterpret_as_uint()
    let c = tbl.cum[tok].reinterpret_as_uint()
    let x_max = ((ANS_L >> ANS_LOG) << 8) * f
    while state >= x_max {
      bytes.push((state & 0xFFU).reinterpret_as_int())
      state = state >> 8
    }
    state = ((state / f) << ANS_LOG) + (state % f) + c
  }
  { bytes, final_state: state, extra_words: extra_vals }
}

pub fn ans_decode_tokens(
  stream : ANSStream,
  ctxs : Array[Int],
  tables : Array[ANSTable],
) -> Array[Int] {
  let n = ctxs.length()
  let out = Array::make(n, 0)
  let mut state = stream.final_state
  let mut pos = stream.bytes.length() - 1
  let mask = (ANS_TAB - 1).reinterpret_as_uint()

  for i = 0; i < n; i = i + 1 {
    let tbl = tables[ctxs[i]]
    let slot = (state & mask).reinterpret_as_int()
    let sym = tbl.slot_sym[slot]
    out[i] = sym
    let f = tbl.freq[sym].reinterpret_as_uint()
    let c = tbl.cum[sym].reinterpret_as_uint()
    state = f * (state >> ANS_LOG) + (slot - c.reinterpret_as_int()).reinterpret_as_uint()
    while state < ANS_L && pos >= 0 {
      state = (state << 8) | stream.bytes[pos].reinterpret_as_uint()
      pos = pos - 1
    }
  }
  out
}
