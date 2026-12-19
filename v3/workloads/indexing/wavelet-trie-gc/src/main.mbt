// Exported Benchmark Entrypoint: Dynamic Wavelet Trie on WasmGC

fn splitmix64(state : Ref[UInt64]) -> UInt64 {
  state.val = state.val + 0x9E3779B97F4A7C15UL
  let mut z = state.val
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn gen_bitstring(rng : Ref[UInt64], idx : Int) -> BitString {
  // Structured hierarchical bit-strings (IPv4/IPv6-like prefixes + variable suffixes)
  let prefix_kind = idx & 7
  let len = 4 + ((splitmix64(rng) % 21UL).reinterpret_as_int64()).to_int()
  let bits : Array[Int] = Array(capacity=len)
  for i = 0; i < len; i = i + 1 {
    if i < 4 {
      bits.push((prefix_kind >> (3 - i)) & 1)
    } else if i < 8 && (idx & 15) < 6 {
      bits.push((i ^ idx) & 1)
    } else {
      bits.push((splitmix64(rng) & 1UL).to_int())
    }
  }
  BitString::from_array(bits)
}

pub fn benchmark() -> UInt64 {
  let rng : Ref[UInt64] = { val: 0xC0FF_EE12_3456_789AUL }
  let wt = WaveletTrie::new()
  let seq : Array[BitString] = Array(capacity=1200)

  // Dynamically append 1200 variable-length bit-strings (triggering LCP splits & bitvector growth)
  for i = 0; i < 1200; i = i + 1 {
    let bs = gen_bitstring(rng, i)
    seq.push(bs)
    wt.append(bs)
  }

  let mut h = 14695981039346656037UL

  // 1. Verify random access across 256 positions
  for q = 0; q < 256; q = q + 1 {
    let idx = (splitmix64(rng) % seq.length().to_uint64()).to_int()
    let got = try {
      wt.access(idx)
    } catch {
      _ => return 0xDEAD0001UL
    }
    if !got.equals(seq[idx]) {
      return 0xDEAD0002UL ^ idx.to_int64().reinterpret_as_uint64()
    }
    h = fnv_u64(h, got.to_hash())
  }

  // Exercise typed exception path
  let oob = try {
    let _ = wt.access(seq.length() + 10)
    0UL
  } catch {
    IndexOutOfBounds(v) => v.to_int64().reinterpret_as_uint64()
  }
  h = fnv_u64(h, oob)

  // 2. Verify rank_prefix & select_prefix round-trip against linear scan
  for q = 0; q < 64; q = q + 1 {
    let sample = seq[(splitmix64(rng) % seq.length().to_uint64()).to_int()]
    let plen = 1 + (q % (if sample.len() > 8 { 8 } else { sample.len() }))
    let pref = sample.slice(0, plen)
    let end_pos = 100 + ((splitmix64(rng) % (seq.length() - 100).to_uint64()).to_int())
    let rp = wt.rank_prefix(pref, end_pos)

    if q < 16 {
      let mut brute = 0
      for i = 0; i < end_pos; i = i + 1 {
        if seq[i].starts_with(pref) {
          brute += 1
        }
      }
      if brute != rp {
        return 0xDEAD0003UL ^ q.to_int64().reinterpret_as_uint64()
      }
    }

    if rp > 0 {
      let k = rp / 2
      let sel = wt.select_prefix(pref, k)
      if sel >= end_pos || !seq[sel].starts_with(pref) {
        return 0xDEAD0004UL ^ q.to_int64().reinterpret_as_uint64()
      }
      let check_rank = wt.rank_prefix(pref, sel)
      if check_rank != k {
        return 0xDEAD0005UL ^ q.to_int64().reinterpret_as_uint64()
      }
      h = fnv_u64(h, sel.to_int64().reinterpret_as_uint64())
    }
    h = fnv_u64(h, rp.to_int64().reinterpret_as_uint64())
  }

  // 3. Verify rank_exact on exact strings (including prefix collisions)
  for q = 0; q < 48; q = q + 1 {
    let target = seq[(q * 23) % seq.length()]
    let pos = seq.length() - (q * 7)
    let re = wt.rank_exact(target, pos)
    if q < 12 {
      let mut brute = 0
      for i = 0; i < pos; i = i + 1 {
        if seq[i].equals(target) {
          brute += 1
        }
      }
      if brute != re {
        return 0xDEAD0006UL ^ q.to_int64().reinterpret_as_uint64()
      }
    }
    h = fnv_u64(h, re.to_int64().reinterpret_as_uint64())
  }

  h
}
