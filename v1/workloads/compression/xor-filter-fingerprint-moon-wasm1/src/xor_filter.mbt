/// 8-bit XOR Filter (Graf & Lemire, 2020) via 3-hypergraph peeling and packed storage.

pub struct Xor8Filter {
  seed : UInt64
  block_length : Int
  capacity : Int
  packed_words : FixedArray[UInt]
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

fn get_h0(hash : UInt64, block_len : Int) -> Int {
  let r = (hash & 0xFFFFFFFFUL).to_uint()
  fast_range32(r, block_len)
}

fn get_h1(hash : UInt64, block_len : Int) -> Int {
  let r = ((rotl64(hash, 21)) & 0xFFFFFFFFUL).to_uint()
  block_len + fast_range32(r, block_len)
}

fn get_h2(hash : UInt64, block_len : Int) -> Int {
  let r = ((rotl64(hash, 42)) & 0xFFFFFFFFUL).to_uint()
  2 * block_len + fast_range32(r, block_len)
}

fn fingerprint8(hash : UInt64) -> UInt {
  ((hash ^ (hash >> 32)) & 0xFFUL).to_uint()
}

fn get_fp(packed_words : FixedArray[UInt], idx : Int) -> UInt {
  let w = packed_words[idx >> 2]
  let shift = (idx & 3) * 8
  (w >> shift) & 0xFFU
}

fn set_fp(packed_words : FixedArray[UInt], idx : Int, fp : UInt) -> Unit {
  let wi = idx >> 2
  let shift = (idx & 3) * 8
  let mask = 0xFFU << shift
  packed_words[wi] = (packed_words[wi] & mask.lnot()) | ((fp & 0xFFU) << shift)
}

pub fn build_xor8(keys : FixedArray[UInt64], n : Int) -> (Xor8Filter, Bool) {
  let raw_cap = ((123 * n) / 100) + 32
  let block_length = (raw_cap + 2) / 3
  let capacity = block_length * 3
  let word_count = (capacity + 3) >> 2

  let t2count = FixedArray::make(capacity, 0)
  let t2hash = FixedArray::make(capacity, 0UL)
  let alone = FixedArray::make(capacity, 0)
  let reverse_order = FixedArray::make(n, 0UL)
  let reverse_h = FixedArray::make(n, 0)

  let mut seed = 0x13579BDF2468ACE0UL
  let mut attempts = 0

  while attempts < 16 {
    for i = 0; i < capacity; i = i + 1 {
      t2count[i] = 0
      t2hash[i] = 0UL
    }

    // 1. Populate 3-hypergraph vertex incidence counts & XOR edge hashes
    for i = 0; i < n; i = i + 1 {
      let h = mix_key(keys[i], seed)
      let h0 = get_h0(h, block_length)
      let h1 = get_h1(h, block_length)
      let h2 = get_h2(h, block_length)
      t2count[h0] = t2count[h0] + 1
      t2hash[h0] = t2hash[h0] ^ h
      t2count[h1] = t2count[h1] + 1
      t2hash[h1] = t2hash[h1] ^ h
      t2count[h2] = t2count[h2] + 1
      t2hash[h2] = t2hash[h2] ^ h
    }

    // 2. Seed peeling queue with all degree-1 vertices
    let mut q_head = 0
    let mut q_tail = 0
    for i = 0; i < capacity; i = i + 1 {
      if t2count[i] == 1 {
        alone[q_tail] = i
        q_tail = q_tail + 1
      }
    }

    // 3. Linear-time hypergraph peeling
    let mut rev_size = 0
    while q_head < q_tail {
      let v = alone[q_head]
      q_head = q_head + 1
      if t2count[v] == 1 {
        let h = t2hash[v]
        let found_slot = if v < block_length {
          0
        } else if v < 2 * block_length {
          1
        } else {
          2
        }
        reverse_order[rev_size] = h
        reverse_h[rev_size] = found_slot
        rev_size = rev_size + 1

        let h0 = get_h0(h, block_length)
        let h1 = get_h1(h, block_length)
        let h2 = get_h2(h, block_length)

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
      }
    }

    if rev_size == n {
      // 4. Reverse-order assignment into packed 32-bit fingerprint array
      let packed_words = FixedArray::make(word_count, 0U)
      let mut idx = n - 1
      while idx >= 0 {
        let h = reverse_order[idx]
        let found = reverse_h[idx]
        let h0 = get_h0(h, block_length)
        let h1 = get_h1(h, block_length)
        let h2 = get_h2(h, block_length)
        let fp = fingerprint8(h)
        let xor_val = fp ^ get_fp(packed_words, h0) ^ get_fp(packed_words, h1) ^ get_fp(packed_words, h2)
        let target_slot = if found == 0 {
          h0
        } else if found == 1 {
          h1
        } else {
          h2
        }
        set_fp(packed_words, target_slot, xor_val)
        idx = idx - 1
      }

      return ({ seed, block_length, capacity, packed_words }, true)
    }

    seed = splitmix64(seed + 0xA5A5A5A5A5A5A5A5UL)
    attempts = attempts + 1
  }

  ({ seed, block_length, capacity, packed_words: FixedArray::make(1, 0U) }, false)
}

pub fn xor8_contains(filter : Xor8Filter, key : UInt64) -> Bool {
  let h = mix_key(key, filter.seed)
  let h0 = get_h0(h, filter.block_length)
  let h1 = get_h1(h, filter.block_length)
  let h2 = get_h2(h, filter.block_length)
  let fp = fingerprint8(h)
  let got = get_fp(filter.packed_words, h0) ^
    get_fp(filter.packed_words, h1) ^
    get_fp(filter.packed_words, h2)
  got == fp
}
