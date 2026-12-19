// Real RFC 1951 Deflate Dynamic-Huffman Bitstream Encoder & Independent Inflate Decoder

priv struct BitWriter {
  bytes : Array[Int]
  mut cur_byte : Int
  mut bit_pos : Int
}

fn BitWriter::new() -> BitWriter {
  { bytes: Array(capacity=1024), cur_byte: 0, bit_pos: 0 }
}

fn BitWriter::write_bits(self : BitWriter, val : Int, nbits : Int) -> Unit {
  for i = 0; i < nbits; i = i + 1 {
    let b = (val >> i) & 1
    self.cur_byte = self.cur_byte | (b << self.bit_pos)
    self.bit_pos = self.bit_pos + 1
    if self.bit_pos == 8 {
      self.bytes.push(self.cur_byte)
      self.cur_byte = 0
      self.bit_pos = 0
    }
  }
}

fn BitWriter::write_huff_code(self : BitWriter, code_msb : Int, nbits : Int) -> Unit {
  // RFC 1951 Huffman codes are transmitted MSB-first
  for i = nbits - 1; i >= 0; i = i - 1 {
    let b = (code_msb >> i) & 1
    self.cur_byte = self.cur_byte | (b << self.bit_pos)
    self.bit_pos = self.bit_pos + 1
    if self.bit_pos == 8 {
      self.bytes.push(self.cur_byte)
      self.cur_byte = 0
      self.bit_pos = 0
    }
  }
}

fn BitWriter::finish(self : BitWriter) -> Array[Int] {
  if self.bit_pos > 0 {
    self.bytes.push(self.cur_byte)
  }
  self.bytes
}

fn build_canonical_codes(lengths : Array[Int], max_bits : Int) -> Array[Int] {
  let n = lengths.length()
  let bl_count = Array::make(max_bits + 1, 0)
  for i = 0; i < n; i = i + 1 {
    let l = lengths[i]
    if l > 0 { bl_count[l] = bl_count[l] + 1 }
  }
  let next_code = Array::make(max_bits + 1, 0)
  let mut code = 0
  for bits = 1; bits <= max_bits; bits = bits + 1 {
    code = (code + bl_count[bits - 1]) << 1
    next_code[bits] = code
  }
  let codes = Array::make(n, 0)
  for i = 0; i < n; i = i + 1 {
    let l = lengths[i]
    if l > 0 {
      codes[i] = next_code[l]
      next_code[l] = next_code[l] + 1
    }
  }
  codes
}

pub fn deflate_encode_split_blocks(
  tokens : Array[DeflateToken],
  cuts : Array[Int],
) -> Array[Int] {
  let bw = BitWriter::new()
  let num_blocks = cuts.length() - 1
  for blk = 0; blk < num_blocks; blk = blk + 1 {
    let start = cuts[blk]
    let end = cuts[blk + 1]
    let bfinal = if blk == num_blocks - 1 { 1 } else { 0 }

    let ll_freqs = Array::make(286, 0)
    let d_freqs = Array::make(30, 0)
    for k = start; k < end; k = k + 1 {
      let t = tokens[k]
      ll_freqs[t.litlen] = ll_freqs[t.litlen] + 1
      if t.litlen >= 257 {
        d_freqs[t.dist_sym] = d_freqs[t.dist_sym] + 1
      }
    }
    ll_freqs[256] = 1

    let ll_lens = build_limited_code_lengths(ll_freqs, 286, 15)
    let d_lens = build_limited_code_lengths(d_freqs, 30, 15)
    let mut any_d = false
    for i = 0; i < 30; i = i + 1 {
      if d_lens[i] > 0 { any_d = true }
    }
    if !any_d { d_lens[0] = 1 }

    let rle = rle_encode_code_lengths(ll_lens, d_lens)
    let cl_codes = build_canonical_codes(rle.cl_lengths, 7)
    let ll_codes = build_canonical_codes(ll_lens, 15)
    let d_codes = build_canonical_codes(d_lens, 15)

    bw.write_bits(bfinal, 1)
    bw.write_bits(2, 2) // BTYPE = 10 (dynamic Huffman)
    bw.write_bits(rle.hlit - 257, 5)
    bw.write_bits(rle.hdist - 1, 5)
    bw.write_bits(rle.hclen - 4, 4)

    for k = 0; k < rle.hclen; k = k + 1 {
      bw.write_bits(rle.cl_lengths[cl_order[k]], 3)
    }
    for k = 0; k < rle.rle_syms.length(); k = k + 1 {
      let sym = rle.rle_syms[k]
      bw.write_huff_code(cl_codes[sym], rle.cl_lengths[sym])
      if rle.rle_ebits[k] > 0 {
        bw.write_bits(rle.rle_evals[k], rle.rle_ebits[k])
      }
    }

    // Encode block tokens
    for k = start; k < end; k = k + 1 {
      let t = tokens[k]
      bw.write_huff_code(ll_codes[t.litlen], ll_lens[t.litlen])
      if t.len_ebits > 0 {
        bw.write_bits(t.len_eval, t.len_ebits)
      }
      if t.litlen >= 257 {
        bw.write_huff_code(d_codes[t.dist_sym], d_lens[t.dist_sym])
        if t.dist_ebits > 0 {
          bw.write_bits(t.dist_eval, t.dist_ebits)
        }
      }
    }
    // EOB
    bw.write_huff_code(ll_codes[256], ll_lens[256])
  }
  bw.finish()
}

priv struct BitReader {
  bytes : Array[Int]
  mut byte_pos : Int
  mut bit_pos : Int
}

fn BitReader::read_bit(self : BitReader) -> Int {
  if self.byte_pos >= self.bytes.length() {
    return 0
  }
  let b = (self.bytes[self.byte_pos] >> self.bit_pos) & 1
  self.bit_pos = self.bit_pos + 1
  if self.bit_pos == 8 {
    self.bit_pos = 0
    self.byte_pos = self.byte_pos + 1
  }
  b
}

fn BitReader::read_bits(self : BitReader, nbits : Int) -> Int {
  let mut v = 0
  for i = 0; i < nbits; i = i + 1 {
    v = v | (self.read_bit() << i)
  }
  v
}

priv enum DecodeNode {
  DEmpty
  DLeaf(Int)
  DBranch(DecodeNode, DecodeNode)
}

fn insert_code(node : DecodeNode, code : Int, bits_left : Int, sym : Int) -> DecodeNode {
  if bits_left == 0 {
    return DLeaf(sym)
  }
  let bit = (code >> (bits_left - 1)) & 1
  match node {
    DEmpty =>
      if bit == 0 {
        DBranch(insert_code(DEmpty, code, bits_left - 1, sym), DEmpty)
      } else {
        DBranch(DEmpty, insert_code(DEmpty, code, bits_left - 1, sym))
      }
    DBranch(l, r) =>
      if bit == 0 {
        DBranch(insert_code(l, code, bits_left - 1, sym), r)
      } else {
        DBranch(l, insert_code(r, code, bits_left - 1, sym))
      }
    DLeaf(_) => node
  }
}

fn build_decode_tree(lengths : Array[Int], max_bits : Int) -> DecodeNode {
  let codes = build_canonical_codes(lengths, max_bits)
  let mut root = DEmpty
  for s = 0; s < lengths.length(); s = s + 1 {
    if lengths[s] > 0 {
      root = insert_code(root, codes[s], lengths[s], s)
    }
  }
  root
}

fn decode_sym(br : BitReader, root : DecodeNode) -> Int {
  let mut cur = root
  while true {
    match cur {
      DLeaf(s) => return s
      DBranch(l, r) => {
        let bit = br.read_bit()
        cur = if bit == 0 { l } else { r }
      }
      DEmpty => return -1
    }
  }
  -1
}

pub fn inflate_decode(compressed : Array[Int]) -> Array[Int] {
  let br : BitReader = { bytes: compressed, byte_pos: 0, bit_pos: 0 }
  let out : Array[Int] = Array(capacity=compressed.length() * 2)
  let mut bfinal = 0
  while bfinal == 0 {
    bfinal = br.read_bit()
    let btype = br.read_bits(2)
    if btype != 2 {
      break
    }
    let hlit = br.read_bits(5) + 257
    let hdist = br.read_bits(5) + 1
    let hclen = br.read_bits(4) + 4

    let cl_lens = Array::make(19, 0)
    for i = 0; i < hclen; i = i + 1 {
      cl_lens[cl_order[i]] = br.read_bits(3)
    }
    let cl_tree = build_decode_tree(cl_lens, 7)

    let total_cl = hlit + hdist
    let combined = Array::make(total_cl, 0)
    let mut idx = 0
    while idx < total_cl {
      let sym = decode_sym(br, cl_tree)
      if sym < 16 {
        combined[idx] = sym
        idx = idx + 1
      } else if sym == 16 {
        let rep = br.read_bits(2) + 3
        let prev = combined[idx - 1]
        for _r = 0; _r < rep; _r = _r + 1 {
          combined[idx] = prev
          idx = idx + 1
        }
      } else if sym == 17 {
        let rep = br.read_bits(3) + 3
        for _r = 0; _r < rep; _r = _r + 1 {
          combined[idx] = 0
          idx = idx + 1
        }
      } else {
        let rep = br.read_bits(7) + 11
        for _r = 0; _r < rep; _r = _r + 1 {
          combined[idx] = 0
          idx = idx + 1
        }
      }
    }

    let ll_lens = Array::make(hlit, 0)
    for i = 0; i < hlit; i = i + 1 { ll_lens[i] = combined[i] }
    let d_lens = Array::make(hdist, 0)
    for i = 0; i < hdist; i = i + 1 { d_lens[i] = combined[hlit + i] }

    let ll_tree = build_decode_tree(ll_lens, 15)
    let d_tree = build_decode_tree(d_lens, 15)

    while true {
      let sym = decode_sym(br, ll_tree)
      if sym < 0 || sym == 256 {
        break
      }
      if sym < 256 {
        out.push(sym)
      } else {
        let li = sym - 257
        let length = len_base[li] + br.read_bits(len_extra[li])
        let dsym = decode_sym(br, d_tree)
        let dist = dist_base[dsym] + br.read_bits(dist_extra[dsym])
        for _k = 0; _k < length; _k = _k + 1 {
          out.push(out[out.length() - dist])
        }
      }
    }
  }
  out
}
