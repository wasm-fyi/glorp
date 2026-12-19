///|
/// WasmGC Canonical Huffman Prefix Trees and 8-bit fast LUT + tree fallback.
pub enum HuffNode {
  Empty
  Leaf(Int)
  Branch(HuffNode, HuffNode)
}

///|
pub struct HuffTable {
  // Fast 8-bit LSB lookup: packed (len << 16) | symbol, or -1 for deep code
  lut : FixedArray[Int]
  root : HuffNode
  codes : FixedArray[Int] // bit-reversed LSB codes for encoder
  lengths : FixedArray[Int]
  single_sym : Int // >= 0 if alphabet has 0 or 1 symbol
}

///|
fn reverse_bits(code : Int, len : Int) -> Int {
  let mut c = code
  let mut r = 0
  for _i = 0; _i < len; _i = _i + 1 {
    r = (r << 1) | (c & 1)
    c = c >> 1
  }
  r
}

///|
fn insert_node(node : HuffNode, rev_code : Int, depth : Int, total_len : Int, sym : Int) -> HuffNode {
  if depth == total_len {
    return Leaf(sym)
  }
  let bit = (rev_code >> depth) & 1
  match node {
    Empty => {
      let child = insert_node(Empty, rev_code, depth + 1, total_len, sym)
      if bit == 0 { Branch(child, Empty) } else { Branch(Empty, child) }
    }
    Branch(l, r) => {
      if bit == 0 {
        Branch(insert_node(l, rev_code, depth + 1, total_len, sym), r)
      } else {
        Branch(l, insert_node(r, rev_code, depth + 1, total_len, sym))
      }
    }
    Leaf(_) => node
  }
}

///|
pub fn build_huff_table(code_lengths : FixedArray[Int]) -> HuffTable {
  let n = code_lengths.length()
  let codes = FixedArray::make(n, 0)
  let lut = FixedArray::make(256, -1)

  let mut nonzero = 0
  let mut last_sym = 0
  let mut max_len = 0
  for i = 0; i < n; i = i + 1 {
    let l = code_lengths[i]
    if l > 0 {
      nonzero = nonzero + 1
      last_sym = i
      if l > max_len {
        max_len = l
      }
    }
  }

  if nonzero == 0 {
    return { lut, root: Leaf(0), codes, lengths: code_lengths, single_sym: 0 }
  }
  if nonzero == 1 {
    codes[last_sym] = 0
    return { lut, root: Leaf(last_sym), codes, lengths: code_lengths, single_sym: last_sym }
  }

  let bl_count = FixedArray::make(16, 0)
  for i = 0; i < n; i = i + 1 {
    let l = code_lengths[i]
    if l > 0 && l < 16 {
      bl_count[l] = bl_count[l] + 1
    }
  }

  let next_code = FixedArray::make(16, 0)
  let mut code = 0
  for bits = 1; bits <= 15; bits = bits + 1 {
    code = (code + bl_count[bits - 1]) << 1
    next_code[bits] = code
  }

  let mut root = Empty
  for sym = 0; sym < n; sym = sym + 1 {
    let l = code_lengths[sym]
    if l > 0 && l < 16 {
      let msb_code = next_code[l]
      next_code[l] = msb_code + 1
      let lsb_code = reverse_bits(msb_code, l)
      codes[sym] = lsb_code
      root = insert_node(root, lsb_code, 0, l, sym)
      if l <= 8 {
        let step = 1 << l
        let entry = (l << 16) | sym
        let mut idx = lsb_code
        while idx < 256 {
          lut[idx] = entry
          idx = idx + step
        }
      }
    }
  }

  { lut, root, codes, lengths: code_lengths, single_sym: -1 }
}

///|
pub fn HuffTable::read_symbol(self : HuffTable, br : BitReader) -> Int {
  if self.single_sym >= 0 {
    return self.single_sym
  }
  let peek = br.peek_bits(8)
  let entry = self.lut[peek]
  if entry >= 0 {
    br.drop_bits(entry >> 16)
    return entry & 0xffff
  }
  let mut node = self.root
  while true {
    match node {
      Leaf(sym) => return sym
      Branch(l, r) => {
        let b = br.read_bits(1)
        node = if b == 0 { l } else { r }
      }
      Empty => return 0
    }
  }
  0
}

///|
pub fn HuffTable::write_symbol(self : HuffTable, bw : BitWriter, sym : Int) -> Unit {
  if self.single_sym >= 0 {
    return
  }
  bw.write_bits(self.codes[sym], self.lengths[sym])
}

///|
/// Builds canonical Huffman lengths from symbol frequencies using greedy package-merge / heapless Kraft-safe length assignment (max_bits <= 14).
pub fn build_code_lengths_from_hist(hist : FixedArray[Int], max_bits : Int) -> FixedArray[Int] {
  let n = hist.length()
  let lens = FixedArray::make(n, 0)
  let syms : Array[Int] = []
  for i = 0; i < n; i = i + 1 {
    if hist[i] > 0 {
      syms.push(i)
    }
  }
  let m = syms.length()
  if m == 0 {
    return lens
  }
  if m == 1 {
    lens[syms[0]] = 1
    return lens
  }

  // Sort active symbols descending by frequency (deterministic tie-break by symbol index)
  for i = 1; i < m; i = i + 1 {
    let s = syms[i]
    let f = hist[s]
    let mut j = i - 1
    while j >= 0 && (hist[syms[j]] < f || (hist[syms[j]] == f && syms[j] > s)) {
      syms[j + 1] = syms[j]
      j = j - 1
    }
    syms[j + 1] = s
  }

  // Standard Huffman merge on sorted frequencies via two-queue O(m) algorithm,
  // with length clamping if depth exceeds max_bits.
  let leaves_freq = FixedArray::make(m, 0)
  let depth = FixedArray::make(2 * m, 0)
  let parent = FixedArray::make(2 * m, -1)
  for i = 0; i < m; i = i + 1 {
    leaves_freq[i] = hist[syms[m - 1 - i]] // ascending frequency
  }

  let internal_freq = FixedArray::make(m, 0)
  let mut l_idx = 0
  let mut r_head = 0
  let mut r_tail = 0

  for k = 0; k < m - 1; k = k + 1 {
    // Pick two smallest from leaves_freq[l_idx..m) and internal_freq[r_head..r_tail)
    let mut node_a = 0
    let mut fa = 0
    if l_idx < m && (r_head >= r_tail || leaves_freq[l_idx] <= internal_freq[r_head]) {
      node_a = l_idx
      fa = leaves_freq[l_idx]
      l_idx = l_idx + 1
    } else {
      node_a = m + r_head
      fa = internal_freq[r_head]
      r_head = r_head + 1
    }

    let mut node_b = 0
    let mut fb = 0
    if l_idx < m && (r_head >= r_tail || leaves_freq[l_idx] <= internal_freq[r_head]) {
      node_b = l_idx
      fb = leaves_freq[l_idx]
      l_idx = l_idx + 1
    } else {
      node_b = m + r_head
      fb = internal_freq[r_head]
      r_head = r_head + 1
    }

    let new_node = m + r_tail
    internal_freq[r_tail] = fa + fb
    parent[node_a] = new_node
    parent[node_b] = new_node
    r_tail = r_tail + 1
  }

  // Compute depths top-down
  let root = m + (m - 2)
  depth[root] = 0
  let mut k = root - 1
  while k >= 0 {
    let p = parent[k]
    if p >= 0 {
      depth[k] = depth[p] + 1
    }
    k = k - 1
  }

  // Assign lengths and enforce Kraft sum <= 2^max_bits if clamped
  let mut needs_clamp = false
  for i = 0; i < m; i = i + 1 {
    let mut d = depth[i]
    if d < 1 { d = 1 }
    if d > max_bits {
      d = max_bits
      needs_clamp = true
    }
    lens[syms[m - 1 - i]] = d
  }

  if needs_clamp {
    let target = 1 << max_bits
    let mut kraft = 0
    for i = 0; i < m; i = i + 1 {
      kraft = kraft + (1 << (max_bits - lens[syms[i]]))
    }
    // Increment lengths from least frequent upwards until Kraft <= target
    let mut idx = m - 1
    while kraft > target && idx >= 0 {
      let s = syms[idx]
      if lens[s] < max_bits {
        kraft = kraft - (1 << (max_bits - lens[s]))
        lens[s] = lens[s] + 1
        kraft = kraft + (1 << (max_bits - lens[s]))
      } else {
        idx = idx - 1
      }
    }
  }

  lens
}

///|
let k_code_length_order : FixedArray[Int] = [
  17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
]

///|
pub fn write_huff_table(bw : BitWriter, lens : FixedArray[Int]) -> Unit {
  let n = lens.length()
  let mut nonzero = 0
  let mut sym0 = 0
  let mut sym1 = 0
  for i = 0; i < n; i = i + 1 {
    if lens[i] > 0 {
      if nonzero == 0 {
        sym0 = i
      } else if nonzero == 1 {
        sym1 = i
      }
      nonzero = nonzero + 1
    }
  }

  if nonzero <= 2 {
    bw.write_bits(1, 1) // simple code
    let num_symbols = if nonzero <= 1 { 0 } else { 1 }
    bw.write_bits(num_symbols, 1)
    let is_first_8bits = if sym0 > 1 { 1 } else { 0 }
    bw.write_bits(is_first_8bits, 1)
    bw.write_bits(sym0, if is_first_8bits == 1 { 8 } else { 1 })
    if num_symbols == 1 {
      bw.write_bits(sym1, 8)
    }
    return
  }

  // Normal canonical code-length encoding
  bw.write_bits(0, 1)
  let cl_hist = FixedArray::make(19, 0)
  for i = 0; i < n; i = i + 1 {
    cl_hist[lens[i]] = cl_hist[lens[i]] + 1
  }
  let cl_lens = build_code_lengths_from_hist(cl_hist, 7)
  let cl_tbl = build_huff_table(cl_lens)

  bw.write_bits(19 - 4, 4) // num_code_lengths - 4
  for i = 0; i < 19; i = i + 1 {
    bw.write_bits(cl_lens[k_code_length_order[i]], 3)
  }
  bw.write_bits(0, 1) // use_max_symbol = 0 -> read all n symbols
  for i = 0; i < n; i = i + 1 {
    cl_tbl.write_symbol(bw, lens[i])
  }
}

///|
pub fn read_huff_table(br : BitReader, alphabet_size : Int) -> HuffTable {
  let simple = br.read_bits(1)
  let lens = FixedArray::make(alphabet_size, 0)
  if simple == 1 {
    let num_symbols = br.read_bits(1) + 1
    let is_first_8 = br.read_bits(1)
    let sym0 = br.read_bits(if is_first_8 == 1 { 8 } else { 1 })
    if num_symbols == 1 {
      lens[sym0] = 1
      let t = build_huff_table(lens)
      return { lut: t.lut, root: Leaf(sym0), codes: t.codes, lengths: lens, single_sym: sym0 }
    } else {
      let sym1 = br.read_bits(8)
      lens[sym0] = 1
      lens[sym1] = 1
      return build_huff_table(lens)
    }
  }

  let num_cl = br.read_bits(4) + 4
  let cl_lens = FixedArray::make(19, 0)
  for i = 0; i < num_cl; i = i + 1 {
    cl_lens[k_code_length_order[i]] = br.read_bits(3)
  }
  let cl_tbl = build_huff_table(cl_lens)

  let use_max_sym = br.read_bits(1)
  let max_sym = if use_max_sym == 1 {
    let bits = 2 + 2 * br.read_bits(3)
    br.read_bits(bits) + 2
  } else {
    alphabet_size
  }

  let mut prev_len = 8
  let mut i = 0
  while i < max_sym && i < alphabet_size {
    let sym = cl_tbl.read_symbol(br)
    if sym < 16 {
      lens[i] = sym
      if sym != 0 {
        prev_len = sym
      }
      i = i + 1
    } else if sym == 16 {
      let rep = 3 + br.read_bits(2)
      for _k = 0; _k < rep && i < alphabet_size; _k = _k + 1 {
        lens[i] = prev_len
        i = i + 1
      }
    } else if sym == 17 {
      let rep = 3 + br.read_bits(3)
      for _k = 0; _k < rep && i < alphabet_size; _k = _k + 1 {
        lens[i] = 0
        i = i + 1
      }
    } else {
      let rep = 11 + br.read_bits(7)
      for _k = 0; _k < rep && i < alphabet_size; _k = _k + 1 {
        lens[i] = 0
        i = i + 1
      }
    }
  }
  build_huff_table(lens)
}
