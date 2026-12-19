///|
/// GC-allocated Huffman tree node for Vorbis I codebook decoding.
pub enum HuffNode {
  Leaf(Int)
  Branch(HuffNode, HuffNode)
  Empty
}

///|
pub struct Codebook {
  tree : HuffNode
  codewords : FixedArray[UInt]
  lengths : FixedArray[Int]
  dim : Int
  vq_lut : FixedArray[Double]
}

///|
pub struct BitReader {
  data : Bytes
  mut byte_pos : Int
  mut bit_pos : Int
}

///|
pub fn BitReader::new(data : Bytes) -> BitReader {
  { data, byte_pos: 0, bit_pos: 0 }
}

///|
/// Vorbis I LSB-first bit reader.
pub fn BitReader::read_bits(self : BitReader, n : Int) -> Int {
  let mut acc = 0
  let mut i = 0
  while i < n {
    if self.byte_pos >= self.data.length() {
      return acc
    }
    let b = self.data[self.byte_pos].to_int()
    let bit = (b >> self.bit_pos) & 1
    acc = acc | (bit << i)
    self.bit_pos = self.bit_pos + 1
    if self.bit_pos == 8 {
      self.bit_pos = 0
      self.byte_pos = self.byte_pos + 1
    }
    i = i + 1
  }
  acc
}

///|
/// Walk GC Huffman tree bit-by-bit (0 = left, 1 = right).
pub fn BitReader::read_huff(self : BitReader, root : HuffNode) -> Int {
  let mut cur = root
  while true {
    match cur {
      Leaf(sym) => return sym
      Branch(left, right) => {
        let bit = self.read_bits(1)
        cur = if bit == 0 { left } else { right }
      }
      Empty => return -1
    }
  }
  -1
}

///|
pub struct BitWriter {
  buf : @buffer.Buffer
  mut cur_byte : Int
  mut bit_pos : Int
}

///|
pub fn BitWriter::new() -> BitWriter {
  { buf: @buffer.Buffer(capacity=512), cur_byte: 0, bit_pos: 0 }
}

///|
pub fn BitWriter::write_bits(self : BitWriter, val : Int, n : Int) -> Unit {
  let mut i = 0
  while i < n {
    let bit = (val >> i) & 1
    self.cur_byte = self.cur_byte | (bit << self.bit_pos)
    self.bit_pos = self.bit_pos + 1
    if self.bit_pos == 8 {
      self.buf.write_byte(self.cur_byte.to_byte())
      self.cur_byte = 0
      self.bit_pos = 0
    }
    i = i + 1
  }
}

///|
pub fn BitWriter::write_huff(self : BitWriter, cb : Codebook, sym : Int) -> Unit {
  let cw = cb.codewords[sym]
  let len = cb.lengths[sym]
  // Codewords are stored MSB-first in cw[len-1..0]; write from MSB down so reader walks root->leaf
  let mut i = len - 1
  while i >= 0 {
    let bit = ((cw >> i) & 1U).reinterpret_as_int()
    self.write_bits(bit, 1)
    i = i - 1
  }
}

///|
pub fn BitWriter::finish(self : BitWriter) -> Bytes {
  if self.bit_pos > 0 {
    self.buf.write_byte(self.cur_byte.to_byte())
    self.cur_byte = 0
    self.bit_pos = 0
  }
  self.buf.to_bytes()
}

///|
fn insert_codeword(node : HuffNode, cw : UInt, depth : Int, total_len : Int, sym : Int) -> HuffNode {
  if depth == total_len {
    return Leaf(sym)
  }
  let shift = total_len - 1 - depth
  let bit = ((cw >> shift) & 1U).reinterpret_as_int()
  match node {
    Empty => {
      let child = insert_codeword(Empty, cw, depth + 1, total_len, sym)
      if bit == 0 { Branch(child, Empty) } else { Branch(Empty, child) }
    }
    Branch(l, r) =>
      if bit == 0 {
        Branch(insert_codeword(l, cw, depth + 1, total_len, sym), r)
      } else {
        Branch(l, insert_codeword(r, cw, depth + 1, total_len, sym))
      }
    Leaf(_) => node
  }
}

///|
/// Vorbis I canonical Huffman codeword assignment + GC tree construction.
pub fn build_codebook(lengths : Array[Int], dim : Int, vq_lut : FixedArray[Double]) -> Codebook {
  let n = lengths.length()
  let lens = FixedArray::make(n, 0)
  let cws = FixedArray::make(n, 0U)
  let marker = FixedArray::make(33, 0U)

  let mut i = 0
  while i < n {
    let len = lengths[i]
    lens[i] = len
    if len > 0 {
      let entry = marker[len]
      cws[i] = entry
      // Update markers at len and propagate carry upward
      let mut j = len
      while j > 0 {
        if (marker[j] & 1U) != 0U {
          if j == 1 {
            marker[1] = marker[1] + 1U
          } else {
            marker[j] = marker[j - 1] << 1
          }
          break
        }
        marker[j] = marker[j] + 1U
        j = j - 1
      }
      // Propagate to longer lengths sharing prefix
      let mut k = len + 1
      while k <= 32 {
        if (marker[k] >> 1) == entry {
          let prev = marker[k]
          marker[k] = marker[k - 1] << 1
          if marker[k] == prev {
            break
          }
        } else {
          break
        }
        k = k + 1
      }
    }
    i = i + 1
  }

  let mut root = Empty
  let mut s = 0
  while s < n {
    if lens[s] > 0 {
      root = insert_codeword(root, cws[s], 0, lens[s], s)
    }
    s = s + 1
  }
  { tree: root, codewords: cws, lengths: lens, dim, vq_lut }
}
