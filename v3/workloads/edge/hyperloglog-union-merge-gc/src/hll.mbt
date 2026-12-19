// WasmGC Sparse-to-Dense HyperLogLog++ PoP Aggregator

const HLL_P : Int = 10
const HLL_M : Int = 1024
const HLL_SPARSE_P : Int = 25
const SPARSE_TMP_CAP : Int = 48
const SPARSE_MAX_LEN : Int = 160

pub enum HllRepr {
  Sparse(Array[UInt], Array[UInt])
  Dense(FixedArray[Byte])
}

pub struct PopHll {
  pop_id : Int
  mut repr : HllRepr
  mut adds : Int
  mut promotions : Int
}

fn mix64(x : UInt64) -> UInt64 {
  let mut z = x
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9UL
  z = (z ^ (z >> 27)) * 0x94d049bb133111ebUL
  z ^ (z >> 31)
}

fn hash_event(pop_id : Int, tenant : Int, key_id : Int) -> UInt64 {
  let mut h = 0x9e3779b97f4a7c15UL ^ pop_id.to_uint64()
  h = mix64(h ^ tenant.to_uint64())
  h = mix64(h ^ (key_id.to_uint64() * 0xd6e8feb86659fd93UL))
  h
}

fn clz64_nonzero(v : UInt64) -> Int {
  if v == 0UL {
    return 64
  }
  let mut x = v
  let mut n = 0
  if (x >> 32) == 0UL { n = n + 32; x = x << 32 }
  if (x >> 48) == 0UL { n = n + 16; x = x << 16 }
  if (x >> 56) == 0UL { n = n + 8; x = x << 8 }
  if (x >> 60) == 0UL { n = n + 4; x = x << 4 }
  if (x >> 62) == 0UL { n = n + 2; x = x << 2 }
  if (x >> 63) == 0UL { n = n + 1 }
  n
}

// Sparse entry encoding (32 bits):
// If bit 0 == 1: full sparse encoding -> bits [31:7] = idx (25 bits), bits [6:1] = rho' (6 bits)
// If bit 0 == 0: compact index-only encoding -> bits [31:7] = idx (25 bits), lowest (p'-p)=15 bits of idx != 0 so rho = rho(idx[15:0])
fn encode_sparse(hash : UInt64) -> UInt {
  let idx = (hash >> (64 - HLL_SPARSE_P)).to_uint() // 25 bits
  let low_mask = (1UL << (HLL_SPARSE_P - HLL_P)) - 1UL // lower 15 bits of sparse idx
  if (idx.to_uint64() & low_mask) == 0UL {
    let tail = hash << HLL_SPARSE_P
    let rho_p = clz64_nonzero(tail) + 1
    let clamped = if rho_p > 63 { 63 } else { rho_p }
    (idx << 7) | ((clamped.reinterpret_as_uint() & 0x3FU) << 1) | 1U
  } else {
    (idx << 7)
  }
}

// Decode sparse token -> (dense_bucket_idx, rho_for_p10)
fn decode_sparse_entry(tok : UInt) -> (Int, Int) {
  let idx25 = (tok >> 7).reinterpret_as_int()
  let dense_idx = idx25 >> (HLL_SPARSE_P - HLL_P)
  if (tok & 1U) == 1U {
    let rho_p = ((tok >> 1) & 0x3FU).reinterpret_as_int()
    (dense_idx, rho_p + (HLL_SPARSE_P - HLL_P))
  } else {
    let rem = (idx25 & ((1 << (HLL_SPARSE_P - HLL_P)) - 1)).to_uint64()
    let shifted = rem << (64 - (HLL_SPARSE_P - HLL_P))
    let rho = clz64_nonzero(shifted) + 1
    (dense_idx, rho)
  }
}

fn sparse_key(tok : UInt) -> UInt {
  tok >> 7
}

fn sort_uints(arr : Array[UInt]) -> Unit {
  let n = arr.length()
  if n <= 1 {
    return
  }
  // Shell sort (deterministic, zero extra allocations, fast on small sparse lists)
  let mut gap = n / 2
  while gap > 0 {
    for i = gap; i < n; i = i + 1 {
      let temp = arr[i]
      let mut j = i
      while j >= gap && arr[j - gap] > temp {
        arr[j] = arr[j - gap]
        j = j - gap
      }
      arr[j] = temp
    }
    gap = gap / 2
  }
}

fn merge_sorted_sparse(a : Array[UInt], b : Array[UInt]) -> Array[UInt] {
  let out : Array[UInt] = Array(capacity=a.length() + b.length())
  let mut i = 0
  let mut j = 0
  while i < a.length() || j < b.length() {
    let next_val = if j >= b.length() {
      let v = a[i]
      i = i + 1
      v
    } else if i >= a.length() {
      let v = b[j]
      j = j + 1
      v
    } else {
      let ka = sparse_key(a[i])
      let kb = sparse_key(b[j])
      if ka < kb {
        let v = a[i]
        i = i + 1
        v
      } else if kb < ka {
        let v = b[j]
        j = j + 1
        v
      } else {
        // Same 25-bit prefix: keep entry with larger rho (larger encoded value when flags match)
        let va = a[i]
        let vb = b[j]
        i = i + 1
        j = j + 1
        if va >= vb { va } else { vb }
      }
    }
    if out.length() > 0 && sparse_key(out[out.length() - 1]) == sparse_key(next_val) {
      let last = out.length() - 1
      if next_val > out[last] {
        out[last] = next_val
      }
    } else {
      out.push(next_val)
    }
  }
  out
}

pub fn PopHll::new(pop_id : Int) -> PopHll {
  {
    pop_id,
    repr: Sparse(Array(capacity=32), Array(capacity=SPARSE_TMP_CAP)),
    adds: 0,
    promotions: 0,
  }
}

fn flush_sparse(sorted : Array[UInt], tmp : Array[UInt]) -> Array[UInt] {
  if tmp.length() == 0 {
    return sorted
  }
  sort_uints(tmp)
  let merged = merge_sorted_sparse(sorted, tmp)
  tmp.clear()
  merged
}

fn promote_to_dense(hll : PopHll) -> FixedArray[Byte] {
  match hll.repr {
    Dense(regs) => regs
    Sparse(sorted, tmp) => {
      let merged = flush_sparse(sorted, tmp)
      let regs = FixedArray::make(HLL_M, b'\x00')
      for i = 0; i < merged.length(); i = i + 1 {
        let (idx, rho) = decode_sparse_entry(merged[i])
        let r = rho.to_byte()
        if r > regs[idx] {
          regs[idx] = r
        }
      }
      hll.repr = Dense(regs)
      hll.promotions = hll.promotions + 1
      regs
    }
  }
}

pub fn PopHll::add_hash(self : PopHll, hash : UInt64) -> Unit {
  self.adds = self.adds + 1
  match self.repr {
    Dense(regs) => {
      let idx = (hash >> (64 - HLL_P)).to_int()
      let w = hash << HLL_P
      let rho = (clz64_nonzero(w) + 1).to_byte()
      if rho > regs[idx] {
        regs[idx] = rho
      }
    }
    Sparse(sorted, tmp) => {
      let tok = encode_sparse(hash)
      tmp.push(tok)
      if tmp.length() >= SPARSE_TMP_CAP {
        let merged = flush_sparse(sorted, tmp)
        if merged.length() > SPARSE_MAX_LEN {
          let regs = FixedArray::make(HLL_M, b'\x00')
          for i = 0; i < merged.length(); i = i + 1 {
            let (idx, rho) = decode_sparse_entry(merged[i])
            let r = rho.to_byte()
            if r > regs[idx] {
              regs[idx] = r
            }
          }
          self.repr = Dense(regs)
          self.promotions = self.promotions + 1
        } else {
          self.repr = Sparse(merged, tmp)
        }
      }
    }
  }
}

pub fn PopHll::merge_from(self : PopHll, other : PopHll) -> Unit {
  match (self.repr, other.repr) {
    (Dense(dst), Dense(src)) => {
      for i = 0; i < HLL_M; i = i + 1 {
        if src[i] > dst[i] {
          dst[i] = src[i]
        }
      }
    }
    (Dense(dst), Sparse(osorted, otmp)) => {
      for i = 0; i < osorted.length(); i = i + 1 {
        let (idx, rho) = decode_sparse_entry(osorted[i])
        let r = rho.to_byte()
        if r > dst[idx] {
          dst[idx] = r
        }
      }
      for i = 0; i < otmp.length(); i = i + 1 {
        let (idx, rho) = decode_sparse_entry(otmp[i])
        let r = rho.to_byte()
        if r > dst[idx] {
          dst[idx] = r
        }
      }
    }
    (Sparse(_, _), Dense(src)) => {
      let dst = promote_to_dense(self)
      for i = 0; i < HLL_M; i = i + 1 {
        if src[i] > dst[i] {
          dst[i] = src[i]
        }
      }
    }
    (Sparse(sa, ta), Sparse(sb, tb)) => {
      let ma = flush_sparse(sa, ta)
      let mb = flush_sparse(sb, tb)
      let merged = merge_sorted_sparse(ma, mb)
      other.repr = Sparse(mb, tb)
      if merged.length() > SPARSE_MAX_LEN {
        let regs = FixedArray::make(HLL_M, b'\x00')
        for i = 0; i < merged.length(); i = i + 1 {
          let (idx, rho) = decode_sparse_entry(merged[i])
          let r = rho.to_byte()
          if r > regs[idx] {
            regs[idx] = r
          }
        }
        self.repr = Dense(regs)
        self.promotions = self.promotions + 1
      } else {
        self.repr = Sparse(merged, ta)
      }
    }
  }
}

// Returns (estimated_cardinality, is_sparse_flag, active_buckets_or_entries)
pub fn PopHll::estimate(self : PopHll) -> (UInt64, Int, Int) {
  match self.repr {
    Sparse(sorted, tmp) => {
      let merged = flush_sparse(sorted, tmp)
      self.repr = Sparse(merged, tmp)
      let n = merged.length()
      let m_sparse = (1 << HLL_SPARSE_P).to_double()
      let est = if n == 0 {
        0UL
      } else {
        let ratio = m_sparse * @math.ln(m_sparse / (m_sparse - n.to_double()))
        (ratio + 0.5).to_uint64()
      }
      (est, 1, n)
    }
    Dense(regs) => {
      let mut sum_inv = 0.0
      let mut zeros = 0
      for i = 0; i < HLL_M; i = i + 1 {
        let v = regs[i].to_int()
        if v == 0 {
          zeros = zeros + 1
        }
        sum_inv = sum_inv + @math.pow(2.0, (-v).to_double())
      }
      let m_f = HLL_M.to_double()
      let alpha_m = 0.7213 / (1.0 + 1.079 / m_f)
      let raw = alpha_m * m_f * m_f / sum_inv
      let est_f = if raw <= 2.5 * m_f && zeros > 0 {
        m_f * @math.ln(m_f / zeros.to_double())
      } else {
        raw
      }
      ((est_f + 0.5).to_uint64(), 0, HLL_M - zeros)
    }
  }
}

pub fn PopHll::digest(self : PopHll) -> UInt64 {
  let buf = Buffer(capacity=256)
  match self.repr {
    Sparse(sorted, tmp) => {
      let merged = flush_sparse(sorted, tmp)
      self.repr = Sparse(merged, tmp)
      buf.write_byte(b'\x01')
      buf.write_int_le(merged.length())
      for i = 0; i < merged.length(); i = i + 1 {
        buf.write_uint_le(merged[i])
      }
    }
    Dense(regs) => {
      buf.write_byte(b'\x02')
      for i = 0; i < HLL_M; i = i + 1 {
        buf.write_byte(regs[i])
      }
    }
  }
  let bytes = buf.to_bytes()
  let mut h = 0xcbf29ce484222325UL
  for i = 0; i < bytes.length(); i = i + 1 {
    h = (h ^ bytes[i].to_uint64()) * 0x100000001b3UL
  }
  h
}
