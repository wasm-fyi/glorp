// Dynamic packed 64-bit-word bitvector with incremental rank/select

pub struct DynBitVec {
  words : Array[UInt64]
  prefix_ones : Array[Int] // cumulative popcount before each 64-bit word
  mut n_bits : Int
  mut total_ones : Int
}

pub fn DynBitVec::new() -> DynBitVec {
  { words: [], prefix_ones: [], n_bits: 0, total_ones: 0 }
}

pub fn DynBitVec::from_repeat(bit : Int, count : Int) -> DynBitVec {
  let bv = DynBitVec::new()
  for i = 0; i < count; i = i + 1 {
    bv.push(bit)
  }
  bv
}

pub fn DynBitVec::len(self : DynBitVec) -> Int {
  self.n_bits
}

pub fn DynBitVec::push(self : DynBitVec, bit : Int) -> Unit {
  let widx = self.n_bits >> 6
  let boff = self.n_bits & 63
  if boff == 0 {
    self.prefix_ones.push(self.total_ones)
    self.words.push(0UL)
  }
  if bit != 0 {
    self.words[widx] = self.words[widx] | (1UL << boff)
    self.total_ones += 1
  }
  self.n_bits += 1
}

pub fn DynBitVec::get(self : DynBitVec, idx : Int) -> Int {
  let widx = idx >> 6
  let boff = idx & 63
  if ((self.words[widx] >> boff) & 1UL) != 0UL { 1 } else { 0 }
}

pub fn DynBitVec::rank1(self : DynBitVec, pos : Int) -> Int {
  if pos <= 0 {
    return 0
  }
  if pos >= self.n_bits {
    return self.total_ones
  }
  let widx = pos >> 6
  let boff = pos & 63
  let base = self.prefix_ones[widx]
  if boff == 0 {
    return base
  }
  let mask = (1UL << boff) - 1UL
  base + (self.words[widx] & mask).popcnt()
}

pub fn DynBitVec::rank0(self : DynBitVec, pos : Int) -> Int {
  let p = if pos < 0 { 0 } else if pos > self.n_bits { self.n_bits } else { pos }
  p - self.rank1(p)
}

fn select_bit_in_word(word : UInt64, k : Int) -> Int {
  let mut x = word
  let mut rem = k
  while rem > 0 {
    x = x & (x - 1UL)
    rem -= 1
  }
  x.ctz()
}

pub fn DynBitVec::select1(self : DynBitVec, k : Int) -> Int {
  if k < 0 || k >= self.total_ones {
    return self.n_bits
  }
  let mut lo = 0
  let mut hi = self.words.length()
  while lo + 1 < hi {
    let mid = (lo + hi) >> 1
    if self.prefix_ones[mid] <= k {
      lo = mid
    } else {
      hi = mid
    }
  }
  let rem = k - self.prefix_ones[lo]
  (lo << 6) + select_bit_in_word(self.words[lo], rem)
}

pub fn DynBitVec::select0(self : DynBitVec, k : Int) -> Int {
  let total_zeros = self.n_bits - self.total_ones
  if k < 0 || k >= total_zeros {
    return self.n_bits
  }
  let mut lo = 0
  let mut hi = self.words.length()
  while lo + 1 < hi {
    let mid = (lo + hi) >> 1
    let z_before = (mid << 6) - self.prefix_ones[mid]
    if z_before <= k {
      lo = mid
    } else {
      hi = mid
    }
  }
  let z_before = (lo << 6) - self.prefix_ones[lo]
  let rem = k - z_before
  (lo << 6) + select_bit_in_word(self.words[lo].lnot(), rem)
}
