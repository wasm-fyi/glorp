// RRR (Raman-Raman-Raman) Compressed Bitvector with O(1) superblock rank & combinatorial block encoding

pub const RRR_BLOCK : Int = 15
pub const RRR_SUPER : Int = 16 // 16 blocks * 15 bits = 240 bits per superblock

pub struct RRRTable {
  binom : Array[Array[Int]] // [16][16]
  class_bits : Array[Int]   // ceil(log2(C(15, c))) for c in 0..15
}

pub fn RRRTable::new() -> RRRTable {
  let binom : Array[Array[Int]] = Array::makei(16, fn(_i) { Array::make(16, 0) })
  for n = 0; n < 16; n = n + 1 {
    binom[n][0] = 1
    for k = 1; k <= n; k = k + 1 {
      binom[n][k] = binom[n - 1][k - 1] + binom[n - 1][k]
    }
  }
  let class_bits = Array::make(16, 0)
  for c = 0; c <= 15; c = c + 1 {
    let cnt = binom[15][c]
    let mut b = 0
    let mut p = 1
    while p < cnt {
      p = p << 1
      b = b + 1
    }
    class_bits[c] = b
  }
  { binom, class_bits }
}

fn popcount15(v : Int) -> Int {
  let mut x = v & 0x7FFF
  let mut c = 0
  while x != 0 {
    x = x & (x - 1)
    c = c + 1
  }
  c
}

fn encode_comb(tbl : RRRTable, bits15 : Int, pop : Int) -> Int {
  let mut rank = 0
  let mut rem = pop
  for i = RRR_BLOCK - 1; i >= 0 && rem > 0; i = i - 1 {
    if ((bits15 >> i) & 1) != 0 {
      rank = rank + tbl.binom[i][rem]
      rem = rem - 1
    }
  }
  rank
}

fn decode_comb(tbl : RRRTable, pop : Int, offset : Int) -> Int {
  let mut res = 0
  let mut rem = pop
  let mut off = offset
  for i = RRR_BLOCK - 1; i >= 0 && rem > 0; i = i - 1 {
    let c = tbl.binom[i][rem]
    if off >= c {
      res = res | (1 << i)
      off = off - c
      rem = rem - 1
    }
  }
  res
}

pub struct RRRBitvec {
  len : Int
  num_blocks : Int
  classes : Array[Int]     // 4-bit class per 15-bit block
  offsets : Array[UInt]    // packed variable-width combinatorial offset stream (32-bit words)
  super_rank : Array[Int]  // cumulative 1s before each superblock
  super_optr : Array[Int]  // bit offset into `offsets` before each superblock
  tbl : RRRTable
}

fn write_bits(words : Array[UInt], bit_pos : Int, width : Int, val : Int) -> Unit {
  if width == 0 {
    return
  }
  let w_idx = bit_pos >> 5
  let b_off = bit_pos & 31
  let uval = val.reinterpret_as_uint()
  words[w_idx] = words[w_idx] | (uval << b_off)
  if b_off + width > 32 {
    words[w_idx + 1] = words[w_idx + 1] | (uval >> (32 - b_off))
  }
}

fn read_bits(words : Array[UInt], bit_pos : Int, width : Int) -> Int {
  if width == 0 {
    return 0
  }
  let w_idx = bit_pos >> 5
  let b_off = bit_pos & 31
  let mut v = words[w_idx] >> b_off
  if b_off + width > 32 {
    v = v | (words[w_idx + 1] << (32 - b_off))
  }
  let mask = if width == 32 { 0xFFFFFFFFU } else { (1U << width) - 1U }
  (v & mask).reinterpret_as_int()
}

pub fn RRRBitvec::build(tbl : RRRTable, bits : Array[Int]) -> RRRBitvec {
  let len = bits.length()
  let num_blocks = (len + RRR_BLOCK - 1) / RRR_BLOCK
  let num_super = (num_blocks + RRR_SUPER - 1) / RRR_SUPER + 1
  let classes = Array::make(num_blocks, 0)
  let super_rank = Array::make(num_super, 0)
  let super_optr = Array::make(num_super, 0)

  // First pass: determine classes & total offset bits
  let mut total_obits = 0
  let mut total_ones = 0
  let block_vals = Array::make(num_blocks, 0)

  for b = 0; b < num_blocks; b = b + 1 {
    if b % RRR_SUPER == 0 {
      let s = b / RRR_SUPER
      super_rank[s] = total_ones
      super_optr[s] = total_obits
    }
    let start = b * RRR_BLOCK
    let mut v = 0
    for j = 0; j < RRR_BLOCK; j = j + 1 {
      let idx = start + j
      if idx < len && bits[idx] != 0 {
        v = v | (1 << j)
      }
    }
    block_vals[b] = v
    let c = popcount15(v)
    classes[b] = c
    total_ones = total_ones + c
    total_obits = total_obits + tbl.class_bits[c]
  }
  if num_blocks % RRR_SUPER == 0 {
    super_rank[num_blocks / RRR_SUPER] = total_ones
    super_optr[num_blocks / RRR_SUPER] = total_obits
  }

  let num_words = (total_obits + 31) / 32 + 2
  let offsets = Array::make(num_words, 0U)
  let mut obit_cursor = 0
  for b = 0; b < num_blocks; b = b + 1 {
    let c = classes[b]
    let w = tbl.class_bits[c]
    if w > 0 {
      let off = encode_comb(tbl, block_vals[b], c)
      write_bits(offsets, obit_cursor, w, off)
      obit_cursor = obit_cursor + w
    }
  }

  { len, num_blocks, classes, offsets, super_rank, super_optr, tbl }
}

/// Number of 1s in bits[0 .. pos)
pub fn RRRBitvec::rank1(self : RRRBitvec, pos : Int) -> Int {
  if pos <= 0 {
    return 0
  }
  let p = if pos > self.len { self.len } else { pos }
  let target_block = p / RRR_BLOCK
  let in_block = p % RRR_BLOCK
  let super_idx = target_block / RRR_SUPER
  let first_block = super_idx * RRR_SUPER

  let mut rank = self.super_rank[super_idx]
  let mut obit = self.super_optr[super_idx]
  for b = first_block; b < target_block; b = b + 1 {
    let c = self.classes[b]
    rank = rank + c
    obit = obit + self.tbl.class_bits[c]
  }

  if in_block > 0 && target_block < self.num_blocks {
    let c = self.classes[target_block]
    let w = self.tbl.class_bits[c]
    let v = if c == 0 {
      0
    } else if c == RRR_BLOCK {
      0x7FFF
    } else {
      let off = read_bits(self.offsets, obit, w)
      decode_comb(self.tbl, c, off)
    }
    let mask = (1 << in_block) - 1
    rank = rank + popcount15(v & mask)
  }
  rank
}

pub fn RRRBitvec::rank0(self : RRRBitvec, pos : Int) -> Int {
  let p = if pos < 0 { 0 } else if pos > self.len { self.len } else { pos }
  p - self.rank1(p)
}

pub fn RRRBitvec::access(self : RRRBitvec, pos : Int) -> Int {
  let target_block = pos / RRR_BLOCK
  let in_block = pos % RRR_BLOCK
  let super_idx = target_block / RRR_SUPER
  let first_block = super_idx * RRR_SUPER

  let mut obit = self.super_optr[super_idx]
  for b = first_block; b < target_block; b = b + 1 {
    obit = obit + self.tbl.class_bits[self.classes[b]]
  }
  let c = self.classes[target_block]
  if c == 0 {
    return 0
  }
  if c == RRR_BLOCK {
    return 1
  }
  let w = self.tbl.class_bits[c]
  let off = read_bits(self.offsets, obit, w)
  let v = decode_comb(self.tbl, c, off)
  (v >> in_block) & 1
}
