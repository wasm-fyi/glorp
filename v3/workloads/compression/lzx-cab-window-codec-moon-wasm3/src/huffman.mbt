// Canonical LZX Huffman encoder & fast table-assisted decoder (max code length 16).

let lzx_max_bits : Int = 16
let lzx_lut_bits : Int = 10
let lzx_lut_size : Int = 1 << lzx_lut_bits

priv struct LzxHuffTable {
  num_syms : Int
  lengths : FixedArray[Int]
  codes : FixedArray[Int] // Canonical codes for encoding
  lut_sym : FixedArray[Int] // Fast 10-bit lookup: >= 0 valid sym, -1 fallback
  lut_len : FixedArray[Int]
  min_code : FixedArray[Int]
  max_code : FixedArray[Int]
  val_ptr : FixedArray[Int]
  sorted_syms : FixedArray[Int]
}

fn LzxHuffTable::new(num_syms : Int) -> LzxHuffTable {
  {
    num_syms,
    lengths: FixedArray::make(num_syms, 0),
    codes: FixedArray::make(num_syms, 0),
    lut_sym: FixedArray::make(lzx_lut_size, -1),
    lut_len: FixedArray::make(lzx_lut_size, 0),
    min_code: FixedArray::make(lzx_max_bits + 1, 0),
    max_code: FixedArray::make(lzx_max_bits + 1, -1),
    val_ptr: FixedArray::make(lzx_max_bits + 1, 0),
    sorted_syms: FixedArray::make(num_syms, 0),
  }
}

fn LzxHuffTable::build(self : LzxHuffTable) -> Unit {
  let bl_count : FixedArray[Int] = FixedArray::make(lzx_max_bits + 1, 0)
  for s = 0; s < self.num_syms; s = s + 1 {
    let l = self.lengths[s]
    if l > 0 && l <= lzx_max_bits {
      bl_count[l] = bl_count[l] + 1
    }
  }

  let next_code : FixedArray[Int] = FixedArray::make(lzx_max_bits + 1, 0)
  let mut code = 0
  let mut k = 0
  for bits = 1; bits <= lzx_max_bits; bits = bits + 1 {
    code = (code + bl_count[bits - 1]) << 1
    next_code[bits] = code
    if bl_count[bits] > 0 {
      self.min_code[bits] = code
      self.max_code[bits] = code + bl_count[bits] - 1
      self.val_ptr[bits] = k
      k = k + bl_count[bits]
    } else {
      self.min_code[bits] = 0
      self.max_code[bits] = -1
      self.val_ptr[bits] = k
    }
  }

  // Assign canonical codes & populate sorted_syms
  let offsets : FixedArray[Int] = FixedArray::make(lzx_max_bits + 1, 0)
  for bits = 1; bits <= lzx_max_bits; bits = bits + 1 {
    offsets[bits] = self.val_ptr[bits]
  }

  self.lut_sym.fill(-1)
  self.lut_len.fill(0)

  for s = 0; s < self.num_syms; s = s + 1 {
    let len = self.lengths[s]
    if len > 0 && len <= lzx_max_bits {
      let c = next_code[len]
      next_code[len] = c + 1
      self.codes[s] = c
      self.sorted_syms[offsets[len]] = s
      offsets[len] = offsets[len] + 1

      if len <= lzx_lut_bits {
        let shift = lzx_lut_bits - len
        let base = c << shift
        let fill_count = 1 << shift
        for j = 0; j < fill_count; j = j + 1 {
          self.lut_sym[base + j] = s
          self.lut_len[base + j] = len
        }
      }
    } else {
      self.codes[s] = 0
    }
  }
}

fn LzxHuffTable::decode(self : LzxHuffTable, br : LzxBitReader) -> Int {
  let peek = br.peek_bits(lzx_lut_bits)
  let fast_sym = self.lut_sym[peek]
  if fast_sym >= 0 {
    br.remove_bits(self.lut_len[peek])
    return fast_sym
  }
  let mut code = 0
  for len = 1; len <= lzx_max_bits; len = len + 1 {
    code = (code << 1) | br.read_bits(1)
    if self.max_code[len] >= 0 && code <= self.max_code[len] {
      let idx = self.val_ptr[len] + (code - self.min_code[len])
      return self.sorted_syms[idx]
    }
  }
  0
}

fn LzxHuffTable::encode(self : LzxHuffTable, bw : LzxBitWriter, sym : Int) -> Unit {
  bw.write_bits(self.codes[sym], self.lengths[sym])
}
