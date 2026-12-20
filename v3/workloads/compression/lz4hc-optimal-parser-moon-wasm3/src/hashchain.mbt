// 64KB hash-chain matchfinder for LZ4-HC optimal and greedy parsing.

let hc_hash_log : Int = 15
let hc_hash_size : Int = 1 << hc_hash_log // 32768
let hc_hash_mask : Int = hc_hash_size - 1
let hc_window_size : Int = 65536
let hc_window_mask : Int = hc_window_size - 1

priv struct HashChain {
  hash_table : FixedArray[Int]
  chain_table : FixedArray[Int]
  mut next_to_update : Int
}

fn HashChain::new() -> HashChain {
  {
    hash_table: FixedArray::make(hc_hash_size, -1),
    chain_table: FixedArray::make(hc_window_size, -1),
    next_to_update: 0,
  }
}

fn HashChain::reset(self : HashChain) -> Unit {
  self.hash_table.fill(-1)
  self.chain_table.fill(-1)
  self.next_to_update = 0
}

fn read_u32_le(buf : FixedArray[Byte], pos : Int) -> UInt {
  buf[pos].to_uint() |
  (buf[pos + 1].to_uint() << 8) |
  (buf[pos + 2].to_uint() << 16) |
  (buf[pos + 3].to_uint() << 24)
}

fn hash4(v : UInt) -> Int {
  let h = (v * 2654435761U) >> (32 - hc_hash_log)
  h.reinterpret_as_int() & hc_hash_mask
}

fn HashChain::insert_up_to(
  self : HashChain,
  src : FixedArray[Byte],
  target : Int
) -> Unit {
  while self.next_to_update <= target {
    let idx = self.next_to_update
    let h = hash4(read_u32_le(src, idx))
    let prev = self.hash_table[h]
    let delta = if prev >= 0 && idx - prev <= max_distance {
      idx - prev
    } else {
      0
    }
    self.chain_table[idx & hc_window_mask] = delta
    self.hash_table[h] = idx
    self.next_to_update = idx + 1
  }
}

// Collects strictly-increasing match lengths at `pos` along with their closest offsets.
// Returns number of entries written into (cand_len, cand_off).
fn HashChain::find_matches(
  self : HashChain,
  src : FixedArray[Byte],
  pos : Int,
  match_limit : Int,
  max_attempts : Int,
  cand_len : FixedArray[Int],
  cand_off : FixedArray[Int]
) -> Int {
  let max_possible = match_limit - pos
  if max_possible < min_match {
    return 0
  }
  self.insert_up_to(src, pos)

  let mut num_cands = 0
  let mut best_len = min_match - 1
  let cur_u32 = read_u32_le(src, pos)

  let mut delta = self.chain_table[pos & hc_window_mask]
  let mut ref_pos = pos - delta
  let mut attempts = max_attempts

  while delta > 0 && ref_pos >= 0 && pos - ref_pos <= max_distance && attempts > 0 {
    attempts = attempts - 1
    if src[ref_pos + best_len] == src[pos + best_len] &&
      read_u32_le(src, ref_pos) == cur_u32 {
      let mut mlen = min_match
      while mlen < max_possible && src[ref_pos + mlen] == src[pos + mlen] {
        mlen = mlen + 1
      }
      if mlen > best_len {
        let off = pos - ref_pos
        // Record sub-lengths from (best_len + 1 .. mlen) for DP optimal parser
        // or cap stored steps if huge
        cand_len[num_cands] = mlen
        cand_off[num_cands] = off
        num_cands = num_cands + 1
        best_len = mlen
        if mlen == max_possible || num_cands >= cand_len.length() {
          break
        }
      }
    }
    let next_delta = self.chain_table[ref_pos & hc_window_mask]
    if next_delta <= 0 {
      break
    }
    delta = next_delta
    ref_pos = ref_pos - delta
  }
  num_cands
}
