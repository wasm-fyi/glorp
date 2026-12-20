/// RFC-1951 Deflate length/distance tables, length-limited Huffman builder,
/// dynamic Deflate block encoder, and Inflate decoder verifier.

let len_base : FixedArray[Int] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67,
  83, 99, 115, 131, 163, 195, 227, 258,
]

let len_extra : FixedArray[Int] = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5,
  5, 5, 0,
]

let dist_base : FixedArray[Int] = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513,
  769, 1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
]

let dist_extra : FixedArray[Int] = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11,
  11, 12, 12, 13, 13,
]

let cl_order : FixedArray[Int] = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
]

pub fn get_length_symbol(length : Int) -> Int {
  if length == 258 {
    return 285
  }
  for i = 0; i < 28; i = i + 1 {
    let next_base = len_base[i + 1]
    if length < next_base {
      return 257 + i
    }
  }
  285
}

pub fn get_length_extra_bits(length : Int) -> Int {
  let sym = get_length_symbol(length) - 257
  len_extra[sym]
}

pub fn get_dist_symbol(dist : Int) -> Int {
  for i = 0; i < 29; i = i + 1 {
    if dist < dist_base[i + 1] {
      return i
    }
  }
  29
}

pub fn get_dist_extra_bits(dist : Int) -> Int {
  dist_extra[get_dist_symbol(dist)]
}

fn bit_reverse(code : UInt, len : Int) -> UInt {
  let mut res = 0U
  let mut v = code
  for _i = 0; _i < len; _i = _i + 1 {
    res = (res << 1) | (v & 1U)
    v = v >> 1
  }
  res
}

/// Build length-limited canonical Huffman bit-lengths (<= max_bits) via
/// bounded-depth binary tree construction + Kraft inequality adjustment.
pub fn build_code_lengths(
  freqs : FixedArray[Int],
  num_syms : Int,
  max_bits : Int,
) -> FixedArray[Int] {
  let lengths = FixedArray::make(num_syms, 0)
  let syms = FixedArray::make(num_syms, 0)
  let sym_freqs = FixedArray::make(num_syms, 0)
  let mut active = 0
  for s = 0; s < num_syms; s = s + 1 {
    if freqs[s] > 0 {
      syms[active] = s
      sym_freqs[active] = freqs[s]
      active = active + 1
    }
  }
  if active == 0 {
    lengths[0] = 1
    return lengths
  }
  if active == 1 {
    lengths[syms[0]] = 1
    return lengths
  }

  // Sort active symbols ascending by frequency (insertion sort on <= 288 items)
  for i = 1; i < active; i = i + 1 {
    let kf = sym_freqs[i]
    let ks = syms[i]
    let mut j = i - 1
    while j >= 0 && sym_freqs[j] > kf {
      sym_freqs[j + 1] = sym_freqs[j]
      syms[j + 1] = syms[j]
      j = j - 1
    }
    sym_freqs[j + 1] = kf
    syms[j + 1] = ks
  }

  // Standard two-queue Huffman tree merge
  let max_nodes = active * 2 + 2
  let weight = FixedArray::make(max_nodes, 0)
  let parent = FixedArray::make(max_nodes, -1)
  for i = 0; i < active; i = i + 1 {
    weight[i] = sym_freqs[i]
  }

  let mut leaf_idx = 0
  let mut internal_head = active
  let mut internal_tail = active
  for _step = 0; _step < active - 1; _step = _step + 1 {
    let pick = fn() -> Int {
      if leaf_idx < active &&
        (
          internal_head >= internal_tail ||
          weight[leaf_idx] <= weight[internal_head]
        ) {
        let idx = leaf_idx
        leaf_idx = leaf_idx + 1
        idx
      } else {
        let idx = internal_head
        internal_head = internal_head + 1
        idx
      }
    }
    let a = pick()
    let b = pick()
    let node = internal_tail
    internal_tail = internal_tail + 1
    weight[node] = weight[a] + weight[b]
    parent[a] = node
    parent[b] = node
  }

  let depth = FixedArray::make(active, 0)
  let mut overflow = false
  for i = 0; i < active; i = i + 1 {
    let mut d = 0
    let mut cur = i
    while parent[cur] >= 0 {
      d = d + 1
      cur = parent[cur]
    }
    if d > max_bits {
      d = max_bits
      overflow = true
    }
    depth[i] = d
  }

  // Enforce Kraft equality sum(2^(max_bits - d)) == 2^max_bits if clamped
  if overflow {
    let target = 1 << max_bits
    let mut kraft = 0
    for i = 0; i < active; i = i + 1 {
      kraft = kraft + (1 << (max_bits - depth[i]))
    }
    // Excess Kraft mass (kraft > target): lengthen shortest-eligible symbols
    while kraft > target {
      let mut best_i = -1
      for i = active - 1; i >= 0; i = i - 1 {
        if depth[i] < max_bits {
          best_i = i
          break
        }
      }
      if best_i < 0 {
        break
      }
      let d = depth[best_i]
      kraft = kraft - (1 << (max_bits - d)) + (1 << (max_bits - d - 1))
      depth[best_i] = d + 1
    }
    // Underflow (kraft < target): shorten longest symbols if needed
    while kraft < target {
      for i = 0; i < active; i = i + 1 {
        if depth[i] > 1 {
          let gain = 1 << (max_bits - depth[i])
          if kraft + gain <= target {
            kraft = kraft + gain
            depth[i] = depth[i] - 1
            if kraft == target {
              break
            }
          }
        }
      }
    }
  }

  for i = 0; i < active; i = i + 1 {
    lengths[syms[i]] = depth[i]
  }
  lengths
}

pub fn build_canonical_codes(
  lengths : FixedArray[Int],
  num_syms : Int,
  max_bits : Int,
) -> FixedArray[UInt] {
  let bl_count = FixedArray::make(max_bits + 1, 0)
  for s = 0; s < num_syms; s = s + 1 {
    let l = lengths[s]
    if l > 0 && l <= max_bits {
      bl_count[l] = bl_count[l] + 1
    }
  }
  let next_code = FixedArray::make(max_bits + 1, 0U)
  let mut code = 0U
  for bits = 1; bits <= max_bits; bits = bits + 1 {
    code = (code + bl_count[bits - 1].reinterpret_as_uint()) << 1
    next_code[bits] = code
  }
  let codes = FixedArray::make(num_syms, 0U)
  for s = 0; s < num_syms; s = s + 1 {
    let l = lengths[s]
    if l != 0 {
      let c = next_code[l]
      next_code[l] = c + 1U
      codes[s] = bit_reverse(c, l)
    }
  }
  codes
}

pub struct DeflateWriter {
  buf : FixedArray[Int]
  mut pos : Int
  mut bit_acc : UInt
  mut bit_cnt : Int
  mut total_bits : Int
}

pub fn DeflateWriter::new(cap : Int) -> DeflateWriter {
  { buf: FixedArray::make(cap, 0), pos: 0, bit_acc: 0U, bit_cnt: 0, total_bits: 0 }
}

fn DeflateWriter::write_bits(self : DeflateWriter, val : UInt, n : Int) -> Unit {
  self.bit_acc = self.bit_acc | (val << self.bit_cnt)
  self.bit_cnt = self.bit_cnt + n
  self.total_bits = self.total_bits + n
  while self.bit_cnt >= 8 {
    self.buf[self.pos] = (self.bit_acc & 0xFFU).reinterpret_as_int()
    self.pos = self.pos + 1
    self.bit_acc = self.bit_acc >> 8
    self.bit_cnt = self.bit_cnt - 8
  }
}

fn DeflateWriter::flush(self : DeflateWriter) -> Int {
  if self.bit_cnt > 0 {
    self.buf[self.pos] = (self.bit_acc & 0xFFU).reinterpret_as_int()
    self.pos = self.pos + 1
    self.bit_acc = 0U
    self.bit_cnt = 0
  }
  self.pos
}

/// Encode an LZ77 token sequence (`tok_lit_len`, `tok_dist`) as a dynamic
/// RFC-1951 Deflate block (BFINAL=1, BTYPE=10). Returns (byte_len, total_bits).
pub fn encode_deflate_dynamic(
  tok_lit_len : FixedArray[Int],
  tok_dist : FixedArray[Int],
  tok_count : Int,
  out_buf : FixedArray[Int],
) -> (Int, Int) {
  let ll_freqs = FixedArray::make(286, 0)
  let d_freqs = FixedArray::make(30, 0)
  ll_freqs[256] = 1 // End-of-block symbol

  for i = 0; i < tok_count; i = i + 1 {
    let d = tok_dist[i]
    let v = tok_lit_len[i]
    if d == 0 {
      ll_freqs[v] = ll_freqs[v] + 1
    } else {
      let lsym = get_length_symbol(v)
      let dsym = get_dist_symbol(d)
      ll_freqs[lsym] = ll_freqs[lsym] + 1
      d_freqs[dsym] = d_freqs[dsym] + 1
    }
  }

  let ll_lens = build_code_lengths(ll_freqs, 286, 15)
  let d_lens = build_code_lengths(d_freqs, 30, 15)
  let ll_codes = build_canonical_codes(ll_lens, 286, 15)
  let d_codes = build_canonical_codes(d_lens, 30, 15)

  let mut hlit = 286
  while hlit > 257 && ll_lens[hlit - 1] == 0 {
    hlit = hlit - 1
  }
  let mut hdist = 30
  while hdist > 1 && d_lens[hdist - 1] == 0 {
    hdist = hdist - 1
  }

  // RLE encode combined code lengths using RFC-1951 symbols 16, 17, 18
  let combined = FixedArray::make(hlit + hdist, 0)
  for i = 0; i < hlit; i = i + 1 {
    combined[i] = ll_lens[i]
  }
  for i = 0; i < hdist; i = i + 1 {
    combined[hlit + i] = d_lens[i]
  }

  let cl_syms = FixedArray::make(hlit + hdist, 0)
  let cl_extra = FixedArray::make(hlit + hdist, 0)
  let cl_freqs = FixedArray::make(19, 0)
  let mut cl_cnt = 0
  let mut ci = 0
  let comb_len = hlit + hdist
  while ci < comb_len {
    let cur = combined[ci]
    let mut run = 1
    while ci + run < comb_len && combined[ci + run] == cur {
      run = run + 1
    }
    if cur == 0 && run >= 3 {
      while run >= 3 {
        if run >= 11 {
          let take = if run > 138 { 138 } else { run }
          cl_syms[cl_cnt] = 18
          cl_extra[cl_cnt] = take - 11
          cl_freqs[18] = cl_freqs[18] + 1
          cl_cnt = cl_cnt + 1
          run = run - take
          ci = ci + take
        } else {
          let take = if run > 10 { 10 } else { run }
          cl_syms[cl_cnt] = 17
          cl_extra[cl_cnt] = take - 3
          cl_freqs[17] = cl_freqs[17] + 1
          cl_cnt = cl_cnt + 1
          run = run - take
          ci = ci + take
        }
      }
      while run > 0 {
        cl_syms[cl_cnt] = 0
        cl_extra[cl_cnt] = 0
        cl_freqs[0] = cl_freqs[0] + 1
        cl_cnt = cl_cnt + 1
        run = run - 1
        ci = ci + 1
      }
    } else {
      cl_syms[cl_cnt] = cur
      cl_extra[cl_cnt] = 0
      cl_freqs[cur] = cl_freqs[cur] + 1
      cl_cnt = cl_cnt + 1
      ci = ci + 1
      run = run - 1
      while run >= 3 {
        let take = if run > 6 { 6 } else { run }
        cl_syms[cl_cnt] = 16
        cl_extra[cl_cnt] = take - 3
        cl_freqs[16] = cl_freqs[16] + 1
        cl_cnt = cl_cnt + 1
        run = run - take
        ci = ci + take
      }
      while run > 0 {
        cl_syms[cl_cnt] = cur
        cl_extra[cl_cnt] = 0
        cl_freqs[cur] = cl_freqs[cur] + 1
        cl_cnt = cl_cnt + 1
        run = run - 1
        ci = ci + 1
      }
    }
  }

  let cl_lens = build_code_lengths(cl_freqs, 19, 7)
  let cl_codes = build_canonical_codes(cl_lens, 19, 7)

  let mut hclen = 19
  while hclen > 4 && cl_lens[cl_order[hclen - 1]] == 0 {
    hclen = hclen - 1
  }

  let w = DeflateWriter::new(out_buf.length())
  w.write_bits(1U, 1) // BFINAL = 1
  w.write_bits(2U, 2) // BTYPE = 10 (Dynamic Huffman)
  w.write_bits((hlit - 257).reinterpret_as_uint(), 5)
  w.write_bits((hdist - 1).reinterpret_as_uint(), 5)
  w.write_bits((hclen - 4).reinterpret_as_uint(), 4)

  for i = 0; i < hclen; i = i + 1 {
    w.write_bits(cl_lens[cl_order[i]].reinterpret_as_uint(), 3)
  }

  for i = 0; i < cl_cnt; i = i + 1 {
    let s = cl_syms[i]
    w.write_bits(cl_codes[s], cl_lens[s])
    if s == 16 {
      w.write_bits(cl_extra[i].reinterpret_as_uint(), 2)
    } else if s == 17 {
      w.write_bits(cl_extra[i].reinterpret_as_uint(), 3)
    } else if s == 18 {
      w.write_bits(cl_extra[i].reinterpret_as_uint(), 7)
    }
  }

  // Write compressed token stream
  for i = 0; i < tok_count; i = i + 1 {
    let d = tok_dist[i]
    let v = tok_lit_len[i]
    if d == 0 {
      w.write_bits(ll_codes[v], ll_lens[v])
    } else {
      let lsym = get_length_symbol(v)
      w.write_bits(ll_codes[lsym], ll_lens[lsym])
      let lex = len_extra[lsym - 257]
      if lex > 0 {
        w.write_bits((v - len_base[lsym - 257]).reinterpret_as_uint(), lex)
      }
      let dsym = get_dist_symbol(d)
      w.write_bits(d_codes[dsym], d_lens[dsym])
      let dex = dist_extra[dsym]
      if dex > 0 {
        w.write_bits((d - dist_base[dsym]).reinterpret_as_uint(), dex)
      }
    }
  }

  w.write_bits(ll_codes[256], ll_lens[256])
  let byte_len = w.flush()
  for i = 0; i < byte_len; i = i + 1 {
    out_buf[i] = w.buf[i]
  }
  (byte_len, w.total_bits)
}

/// RFC-1951 Inflate reader + Huffman decoder to verify Zopfli Deflate output.
pub struct HuffDec {
  count : FixedArray[Int]
  symbol : FixedArray[Int]
}

fn build_huff_dec(lengths : FixedArray[Int], num_syms : Int) -> HuffDec {
  let count = FixedArray::make(16, 0)
  for i = 0; i < num_syms; i = i + 1 {
    let l = lengths[i]
    if l > 0 && l <= 15 {
      count[l] = count[l] + 1
    }
  }
  let offs = FixedArray::make(16, 0)
  for l = 1; l < 15; l = l + 1 {
    offs[l + 1] = offs[l] + count[l]
  }
  let symbol = FixedArray::make(num_syms, 0)
  for s = 0; s < num_syms; s = s + 1 {
    let l = lengths[s]
    if l != 0 {
      symbol[offs[l]] = s
      offs[l] = offs[l] + 1
    }
  }
  { count, symbol }
}

pub struct DeflateReader {
  buf : FixedArray[Int]
  len : Int
  mut pos : Int
  mut bit_acc : UInt
  mut bit_cnt : Int
}

fn DeflateReader::read_bits(self : DeflateReader, n : Int) -> (Int, Bool) {
  while self.bit_cnt < n {
    if self.pos >= self.len {
      return (0, false)
    }
    self.bit_acc = self.bit_acc | (self.buf[self.pos].reinterpret_as_uint() << self.bit_cnt)
    self.pos = self.pos + 1
    self.bit_cnt = self.bit_cnt + 8
  }
  let val = (self.bit_acc & ((1U << n) - 1U)).reinterpret_as_int()
  self.bit_acc = self.bit_acc >> n
  self.bit_cnt = self.bit_cnt - n
  (val, true)
}

fn DeflateReader::decode_symbol(self : DeflateReader, h : HuffDec) -> (Int, Bool) {
  let mut code = 0
  let mut first = 0
  let mut index = 0
  for len = 1; len <= 15; len = len + 1 {
    let (b, ok) = self.read_bits(1)
    if !ok {
      return (0, false)
    }
    code = code | b
    let cnt = h.count[len]
    if code - cnt < first {
      return (h.symbol[index + (code - first)], true)
    }
    index = index + cnt
    first = (first + cnt) << 1
    code = code << 1
  }
  (0, false)
}

pub fn inflate_dynamic_block(
  in_buf : FixedArray[Int],
  in_len : Int,
  out_buf : FixedArray[Int],
) -> (Int, Bool) {
  let r : DeflateReader = { buf: in_buf, len: in_len, pos: 0, bit_acc: 0U, bit_cnt: 0 }
  let (_bfinal, ok0) = r.read_bits(1)
  let (btype, ok1) = r.read_bits(2)
  if !ok0 || !ok1 || btype != 2 {
    return (0, false)
  }
  let (hlit_raw, ok2) = r.read_bits(5)
  let (hdist_raw, ok3) = r.read_bits(5)
  let (hclen_raw, ok4) = r.read_bits(4)
  if !ok2 || !ok3 || !ok4 {
    return (0, false)
  }
  let hlit = hlit_raw + 257
  let hdist = hdist_raw + 1
  let hclen = hclen_raw + 4

  let cl_lens = FixedArray::make(19, 0)
  for i = 0; i < hclen; i = i + 1 {
    let (v, ok) = r.read_bits(3)
    if !ok {
      return (0, false)
    }
    cl_lens[cl_order[i]] = v
  }
  let cl_dec = build_huff_dec(cl_lens, 19)

  let lens = FixedArray::make(hlit + hdist, 0)
  let mut idx = 0
  while idx < hlit + hdist {
    let (sym, ok) = r.decode_symbol(cl_dec)
    if !ok {
      return (0, false)
    }
    if sym < 16 {
      lens[idx] = sym
      idx = idx + 1
    } else if sym == 16 {
      if idx == 0 {
        return (0, false)
      }
      let (rep, okr) = r.read_bits(2)
      if !okr {
        return (0, false)
      }
      let prev = lens[idx - 1]
      for _k = 0; _k < rep + 3; _k = _k + 1 {
        lens[idx] = prev
        idx = idx + 1
      }
    } else if sym == 17 {
      let (rep, okr) = r.read_bits(3)
      if !okr {
        return (0, false)
      }
      for _k = 0; _k < rep + 3; _k = _k + 1 {
        lens[idx] = 0
        idx = idx + 1
      }
    } else {
      let (rep, okr) = r.read_bits(7)
      if !okr {
        return (0, false)
      }
      for _k = 0; _k < rep + 11; _k = _k + 1 {
        lens[idx] = 0
        idx = idx + 1
      }
    }
  }

  let ll_lens = FixedArray::make(286, 0)
  let d_lens = FixedArray::make(30, 0)
  for i = 0; i < hlit; i = i + 1 {
    ll_lens[i] = lens[i]
  }
  for i = 0; i < hdist; i = i + 1 {
    d_lens[i] = lens[hlit + i]
  }

  let ll_dec = build_huff_dec(ll_lens, 286)
  let d_dec = build_huff_dec(d_lens, 30)

  let mut out_pos = 0
  while true {
    let (sym, ok) = r.decode_symbol(ll_dec)
    if !ok {
      return (out_pos, false)
    }
    if sym < 256 {
      out_buf[out_pos] = sym
      out_pos = out_pos + 1
    } else if sym == 256 {
      break
    } else {
      let lidx = sym - 257
      if lidx >= 29 {
        return (out_pos, false)
      }
      let (lex_val, okl) = if len_extra[lidx] > 0 {
        r.read_bits(len_extra[lidx])
      } else {
        (0, true)
      }
      if !okl {
        return (out_pos, false)
      }
      let match_len = len_base[lidx] + lex_val

      let (dsym, okd) = r.decode_symbol(d_dec)
      if !okd || dsym >= 30 {
        return (out_pos, false)
      }
      let (dex_val, okdx) = if dist_extra[dsym] > 0 {
        r.read_bits(dist_extra[dsym])
      } else {
        (0, true)
      }
      if !okdx {
        return (out_pos, false)
      }
      let dist = dist_base[dsym] + dex_val
      if dist > out_pos {
        return (out_pos, false)
      }
      for _k = 0; _k < match_len; _k = _k + 1 {
        out_buf[out_pos] = out_buf[out_pos - dist]
        out_pos = out_pos + 1
      }
    }
  }

  (out_pos, true)
}
