// Deterministic SplitMix64, FNV-1a, and Buzhash rolling-hash chunk splitter

pub fn fnv_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

pub fn mix64(x : UInt64) -> UInt64 {
  let mut z = x + 0x9E3779B97F4A7C15UL
  z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9UL
  z = (z ^ (z >> 27)) * 0x94D049BB133111EBUL
  z ^ (z >> 31)
}

pub struct Buzhash {
  table : Array[UInt64]
  window : Array[UInt64]
  mut pos : Int
  mut hash : UInt64
}

pub fn Buzhash::new() -> Buzhash {
  let table : Array[UInt64] = Array::make(256, 0UL)
  for i = 0; i < 256; i = i + 1 {
    table[i] = mix64(i.to_uint64() * 0x9E3779B97F4A7C15UL ^ 0x517CC1B727220A95UL)
  }
  let window : Array[UInt64] = Array::make(16, 0UL)
  { table, window, pos: 0, hash: 0UL }
}

pub fn Buzhash::reset(self : Buzhash) -> Unit {
  for i = 0; i < 16; i = i + 1 {
    self.window[i] = 0UL
  }
  self.pos = 0
  self.hash = 0UL
}

fn rotl64(v : UInt64, bits : Int) -> UInt64 {
  let b = bits & 63
  if b == 0 {
    v
  } else {
    (v << b) | (v >> (64 - b))
  }
}

pub fn Buzhash::feed_byte(self : Buzhash, b : UInt) -> UInt64 {
  let idx = (b & 255U).reinterpret_as_int()
  let incoming = self.table[idx]
  let outgoing = self.window[self.pos]
  self.window[self.pos] = incoming
  self.pos = (self.pos + 1) & 15
  self.hash = rotl64(self.hash, 1) ^ rotl64(outgoing, 16) ^ incoming
  self.hash
}

pub fn Buzhash::feed_u64(self : Buzhash, v : UInt64) -> UInt64 {
  let mut h = self.hash
  for s = 0; s < 8; s = s + 1 {
    let byte_val = ((v >> (s * 8)) & 255UL).to_uint()
    h = self.feed_byte(byte_val)
  }
  h
}

pub fn is_prolly_boundary(
  bh : Buzhash,
  key : UInt64,
  val : UInt64,
  chunk_len : Int,
  min_fanout : Int,
  max_fanout : Int,
  mask : UInt64,
) -> Bool {
  let h1 = bh.feed_u64(key)
  let h2 = bh.feed_u64(val)
  let combined = h1 ^ h2
  if chunk_len < min_fanout {
    false
  } else if chunk_len >= max_fanout {
    true
  } else {
    (combined & mask) == 0UL
  }
}
