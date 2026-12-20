/// 3-wise and 4-wise Binary Fuse 8-bit static membership filters (Graf & Lemire, 2022).
/// Solves a segmented banded linear system over GF(2)^8 via hypergraph peeling.

pub struct Fuse8 {
  seed : UInt64
  arity : Int
  segment_length : Int
  segment_length_mask : Int
  segment_count_length : Int
  capacity : Int
  fingerprints : FixedArray[UInt]
}

fn splitmix64(x_in : UInt64) -> UInt64 {
  let mut z = x_in + 0x9E3779B97F4A7C15UL
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

fn mix_key(key : UInt64, seed : UInt64) -> UInt64 {
  splitmix64(key ^ seed)
}

fn rotl64(x : UInt64, k : Int) -> UInt64 {
  (x << k) | (x >> (64 - k))
}

fn fast_range32(h : UInt, n : Int) -> Int {
  let prod = h.to_uint64() * n.reinterpret_as_uint().to_uint64()
  (prod >> 32).to_int()
}

fn fingerprint8(hash : UInt64) -> UInt {
  ((hash ^ (hash >> 32)) & 0xFFUL).to_uint()
}

fn next_pow2(v_in : Int) -> Int {
  let mut p = 8
  while p < v_in {
    p = p << 1
  }
  p
}

fn choose_segment_length(arity : Int, n : Int) -> Int {
  if arity == 3 {
    if n <= 256 {
      16
    } else if n <= 1024 {
      32
    } else if n <= 4096 {
      64
    } else {
      next_pow2(n / 64)
    }
  } else {
    if n <= 256 {
      16
    } else if n <= 1024 {
      32
    } else if n <= 8192 {
      64
    } else {
      128
    }
  }
}

fn choose_capacity(arity : Int, n : Int, seg_len : Int) -> (Int, Int) {
  // Graf & Lemire (2022) empirical size factors scaled by 1000.
  let factor_milli = if arity == 3 {
    if n <= 64 {
      2000
    } else if n <= 512 {
      1450
    } else if n <= 2048 {
      1350
    } else if n <= 4096 {
      1300
    } else {
      1220
    }
  } else {
    if n <= 64 {
      2000
    } else if n <= 512 {
      1400
    } else if n <= 2048 {
      1280
    } else if n <= 4096 {
      1220
    } else {
      1150
    }
  }
  let mut num = (n * factor_milli) / 1000 + seg_len * (arity - 1)
  if num < n + seg_len * arity {
    num = n + seg_len * arity
  }
  let mut seg_count = (num + seg_len - 1) / seg_len
  let min_segs = arity + 1
  if seg_count < min_segs {
    seg_count = min_segs
  }
  (seg_count * seg_len, seg_count)
}

fn fuse3_hashes(
  hash : UInt64,
  seg_len : Int,
  seg_mask : Int,
  seg_count_len : Int,
) -> (Int, Int, Int) {
  let r = ((rotl64(hash, 13)) & 0xFFFFFFFFUL).to_uint()
  let h0 = fast_range32(r, seg_count_len * seg_len)
  let h1 = (h0 + seg_len) ^ ((hash >> 18) & seg_mask.to_uint64()).to_int()
  let h2 = (h0 + 2 * seg_len) ^ (hash & seg_mask.to_uint64()).to_int()
  (h0, h1, h2)
}

fn fuse4_hashes(
  hash : UInt64,
  seg_len : Int,
  seg_mask : Int,
  seg_count_len : Int,
) -> (Int, Int, Int, Int) {
  let r = ((rotl64(hash, 11)) & 0xFFFFFFFFUL).to_uint()
  let h0 = fast_range32(r, seg_count_len * seg_len)
  let m = seg_mask.to_uint64()
  let h1 = (h0 + seg_len) ^ ((hash >> 18) & m).to_int()
  let h2 = (h0 + 2 * seg_len) ^ ((hash >> 36) & m).to_int()
  let h3 = (h0 + 3 * seg_len) ^ (hash & m).to_int()
  (h0, h1, h2, h3)
}

pub fn build_binary_fuse8(
  keys : FixedArray[UInt64],
  n : Int,
  arity : Int,
) -> (Fuse8, Bool) {
  let seg_len = choose_segment_length(arity, n)
  let seg_mask = seg_len - 1
  let (capacity, seg_count) = choose_capacity(arity, n, seg_len)
  let seg_count_len = seg_count - (arity - 1)

  let t2count = FixedArray::make(capacity, 0)
  let t2hash = FixedArray::make(capacity, 0UL)
  let alone = FixedArray::make(capacity, 0)
  let rev_hash = FixedArray::make(n, 0UL)
  let rev_pos = FixedArray::make(n, 0)

  let mut seed = 0x2468ACE113579BDFUL
  let mut attempt = 0

  while attempt < 24 {
    for i = 0; i < capacity; i = i + 1 {
      t2count[i] = 0
      t2hash[i] = 0UL
    }

    for i = 0; i < n; i = i + 1 {
      let h = mix_key(keys[i], seed)
      if arity == 3 {
        let (h0, h1, h2) = fuse3_hashes(h, seg_len, seg_mask, seg_count_len)
        t2count[h0] = t2count[h0] + 1
        t2hash[h0] = t2hash[h0] ^ h
        t2count[h1] = t2count[h1] + 1
        t2hash[h1] = t2hash[h1] ^ h
        t2count[h2] = t2count[h2] + 1
        t2hash[h2] = t2hash[h2] ^ h
      } else {
        let (h0, h1, h2, h3) = fuse4_hashes(h, seg_len, seg_mask, seg_count_len)
        t2count[h0] = t2count[h0] + 1
        t2hash[h0] = t2hash[h0] ^ h
        t2count[h1] = t2count[h1] + 1
        t2hash[h1] = t2hash[h1] ^ h
        t2count[h2] = t2count[h2] + 1
        t2hash[h2] = t2hash[h2] ^ h
        t2count[h3] = t2count[h3] + 1
        t2hash[h3] = t2hash[h3] ^ h
      }
    }

    let mut q_head = 0
    let mut q_tail = 0
    for i = 0; i < capacity; i = i + 1 {
      if t2count[i] == 1 {
        alone[q_tail] = i
        q_tail = q_tail + 1
      }
    }

    let mut rev_size = 0
    while q_head < q_tail {
      let v = alone[q_head]
      q_head = q_head + 1
      if t2count[v] == 1 {
        let h = t2hash[v]
        rev_hash[rev_size] = h
        rev_pos[rev_size] = v
        rev_size = rev_size + 1

        if arity == 3 {
          let (h0, h1, h2) = fuse3_hashes(h, seg_len, seg_mask, seg_count_len)
          t2count[h0] = t2count[h0] - 1
          t2hash[h0] = t2hash[h0] ^ h
          if t2count[h0] == 1 {
            alone[q_tail] = h0
            q_tail = q_tail + 1
          }
          t2count[h1] = t2count[h1] - 1
          t2hash[h1] = t2hash[h1] ^ h
          if t2count[h1] == 1 {
            alone[q_tail] = h1
            q_tail = q_tail + 1
          }
          t2count[h2] = t2count[h2] - 1
          t2hash[h2] = t2hash[h2] ^ h
          if t2count[h2] == 1 {
            alone[q_tail] = h2
            q_tail = q_tail + 1
          }
        } else {
          let (h0, h1, h2, h3) = fuse4_hashes(
            h, seg_len, seg_mask, seg_count_len,
          )
          t2count[h0] = t2count[h0] - 1
          t2hash[h0] = t2hash[h0] ^ h
          if t2count[h0] == 1 {
            alone[q_tail] = h0
            q_tail = q_tail + 1
          }
          t2count[h1] = t2count[h1] - 1
          t2hash[h1] = t2hash[h1] ^ h
          if t2count[h1] == 1 {
            alone[q_tail] = h1
            q_tail = q_tail + 1
          }
          t2count[h2] = t2count[h2] - 1
          t2hash[h2] = t2hash[h2] ^ h
          if t2count[h2] == 1 {
            alone[q_tail] = h2
            q_tail = q_tail + 1
          }
          t2count[h3] = t2count[h3] - 1
          t2hash[h3] = t2hash[h3] ^ h
          if t2count[h3] == 1 {
            alone[q_tail] = h3
            q_tail = q_tail + 1
          }
        }
      }
    }

    if rev_size == n {
      let fps = FixedArray::make(capacity, 0U)
      let mut idx = n - 1
      while idx >= 0 {
        let h = rev_hash[idx]
        let target = rev_pos[idx]
        let fp = fingerprint8(h)
        if arity == 3 {
          let (h0, h1, h2) = fuse3_hashes(h, seg_len, seg_mask, seg_count_len)
          // All 3 slots currently hold 0 for `target`, so XOR of all 3 ^ fp solves for `target`.
          fps[target] = fp ^ fps[h0] ^ fps[h1] ^ fps[h2]
        } else {
          let (h0, h1, h2, h3) = fuse4_hashes(
            h, seg_len, seg_mask, seg_count_len,
          )
          fps[target] = fp ^ fps[h0] ^ fps[h1] ^ fps[h2] ^ fps[h3]
        }
        idx = idx - 1
      }
      return (
        {
          seed,
          arity,
          segment_length: seg_len,
          segment_length_mask: seg_mask,
          segment_count_length: seg_count_len,
          capacity,
          fingerprints: fps,
        },
        true,
      )
    }

    seed = splitmix64(seed + 0x9E3779B97F4A7C15UL)
    attempt = attempt + 1
  }

  (
    {
      seed: 0UL,
      arity,
      segment_length: seg_len,
      segment_length_mask: seg_mask,
      segment_count_length: seg_count_len,
      capacity,
      fingerprints: FixedArray::make(1, 0U),
    },
    false,
  )
}

pub fn fuse8_contains(f : Fuse8, key : UInt64) -> Bool {
  let h = mix_key(key, f.seed)
  let fp = fingerprint8(h)
  if f.arity == 3 {
    let (h0, h1, h2) = fuse3_hashes(
      h,
      f.segment_length,
      f.segment_length_mask,
      f.segment_count_length,
    )
    (f.fingerprints[h0] ^ f.fingerprints[h1] ^ f.fingerprints[h2]) == fp
  } else {
    let (h0, h1, h2, h3) = fuse4_hashes(
      h,
      f.segment_length,
      f.segment_length_mask,
      f.segment_count_length,
    )
    (
      f.fingerprints[h0] ^
      f.fingerprints[h1] ^
      f.fingerprints[h2] ^
      f.fingerprints[h3]
    ) == fp
  }
}
