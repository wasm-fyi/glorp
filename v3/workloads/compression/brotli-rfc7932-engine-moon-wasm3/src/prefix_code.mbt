// RFC 7932 Sections 3, 4, 5: Canonical Prefix Codes, Length-Limited Huffman Builder,
// Insert-and-Copy Length Tables, and Distance Code Mapping.

let k_cl_order : FixedArray[Int] = [
  1, 2, 3, 4, 0, 5, 17, 6, 16, 7, 8, 9, 10, 11, 12, 13, 14, 15,
]

let k_cl_prefix_len : FixedArray[Int] = [
  2, 2, 2, 3, 2, 2, 2, 4, 2, 2, 2, 3, 2, 2, 2, 4,
]

let k_cl_prefix_val : FixedArray[Int] = [
  0, 4, 3, 2, 0, 4, 3, 1, 0, 4, 3, 2, 0, 4, 3, 5,
]

// Encoding LUT for code-length-code-lengths 0..5 (LSB-first)
let k_cl_enc_bits : FixedArray[Int] = [0, 7, 3, 2, 1, 15]
let k_cl_enc_len : FixedArray[Int] = [2, 4, 3, 2, 2, 4]

// RFC 7932 Section 5: Insert length base and extra bits (24 codes)
let k_ins_base : FixedArray[Int] = [
  0, 1, 2, 3, 4, 5, 6, 8, 10, 14, 18, 26,
  34, 50, 66, 98, 130, 194, 322, 578, 1090, 2114, 6210, 22594,
]
let k_ins_extra : FixedArray[Int] = [
  0, 0, 0, 0, 0, 0, 1, 1, 2, 2, 3, 3,
  4, 4, 5, 5, 6, 7, 8, 9, 10, 12, 14, 24,
]

// RFC 7932 Section 5: Copy length base and extra bits (24 codes)
let k_copy_base : FixedArray[Int] = [
  2, 3, 4, 5, 6, 7, 8, 9, 10, 12, 14, 18,
  22, 30, 38, 54, 70, 102, 134, 198, 326, 582, 1094, 2118,
]
let k_copy_extra : FixedArray[Int] = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 2, 2,
  3, 3, 4, 4, 5, 5, 6, 7, 8, 9, 10, 24,
]

// 11 groups of 64 symbols for 704-symbol Insert-and-Copy alphabet
let k_iac_ins_range : FixedArray[Int] = [0, 0, 0, 0, 8, 8, 0, 16, 8, 16, 16]
let k_iac_copy_range : FixedArray[Int] = [0, 8, 0, 8, 0, 8, 16, 0, 16, 8, 16]

// RFC 7932 Section 4: Distance short code index & delta
let k_dist_short_idx : FixedArray[Int] = [0, 1, 2, 3, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 1, 1]
let k_dist_short_delta : FixedArray[Int] = [0, 0, 0, 0, -1, 1, -2, 2, -3, 3, -1, 1, -2, 2, -3, 3]

fn reverse_bits(code : Int, nbits : Int) -> Int {
  let mut c = code
  let mut r = 0
  for i = 0; i < nbits; i = i + 1 {
    r = (r << 1) | (c & 1)
    c = c >> 1
  }
  r
}

fn log2_ceil(n : Int) -> Int {
  let mut bits = 0
  let mut v = n - 1
  while v > 0 {
    bits = bits + 1
    v = v >> 1
  }
  bits
}

fn encode_insert_code(ins_len : Int) -> (Int, Int, Int) {
  for i = 23; i >= 0; i = i - 1 {
    if ins_len >= k_ins_base[i] {
      return (i, ins_len - k_ins_base[i], k_ins_extra[i])
    }
  }
  (0, 0, 0)
}

fn encode_copy_code(copy_len : Int) -> (Int, Int, Int) {
  for i = 23; i >= 0; i = i - 1 {
    if copy_len >= k_copy_base[i] {
      return (i, copy_len - k_copy_base[i], k_copy_extra[i])
    }
  }
  (0, 0, 0)
}

fn combine_iac_symbol(ins_code : Int, copy_code : Int, use_dist_zero : Bool) -> Int {
  let ir = ins_code >> 3
  let cr = copy_code >> 3
  let mut group = 2
  if use_dist_zero && ir == 0 && cr <= 1 {
    group = cr
  } else if ir == 0 && cr == 0 {
    group = 2
  } else if ir == 0 && cr == 1 {
    group = 3
  } else if ir == 1 && cr == 0 {
    group = 4
  } else if ir == 1 && cr == 1 {
    group = 5
  } else if ir == 0 && cr == 2 {
    group = 6
  } else if ir == 2 && cr == 0 {
    group = 7
  } else if ir == 1 && cr == 2 {
    group = 8
  } else if ir == 2 && cr == 1 {
    group = 9
  } else {
    group = 10
  }
  (group << 6) | ((ins_code & 7) << 3) | (copy_code & 7)
}

/// Encodes a positive distance (>= 1) with NPOSTFIX=0, NDIRECT=0 into (sym, extra_val, extra_bits).
fn encode_distance_raw(dist : Int) -> (Int, Int, Int) {
  let d = dist + 3
  // floor(log2(d))
  let mut lg = 0
  let mut t = d
  while t > 1 {
    lg = lg + 1
    t = t >> 1
  }
  let ndistbits = lg - 1
  let second_bit = (d >> ndistbits) & 1
  let hcode = ((ndistbits - 1) << 1) | second_bit
  let offset = ((2 + second_bit) << ndistbits) - 4
  let extra = dist - 1 - offset
  (16 + hcode, extra, ndistbits)
}

/// Canonical prefix encoder table (LSB-first codes & bit lengths).
priv struct PrefixEncoder {
  codes : FixedArray[Int]
  lens : FixedArray[Int]
}

/// Builds length-limited canonical Huffman code lengths (max_bits <= 15) from symbol frequencies.
fn build_code_lengths(freqs : FixedArray[Int], alphabet_size : Int, max_bits : Int) -> FixedArray[Int] {
  let lens = FixedArray::make(alphabet_size, 0)

  // Collect active symbols
  let syms : Array[Int] = []
  for s = 0; s < alphabet_size; s = s + 1 {
    if freqs[s] > 0 {
      syms.push(s)
    }
  }
  let n = syms.length()
  if n == 0 {
    return lens
  }
  if n == 1 {
    // Single-symbol simple code uses 0 bits per symbol
    lens[syms[0]] = 1
    return lens
  }
  if n == 2 {
    lens[syms[0]] = 1
    lens[syms[1]] = 1
    return lens
  }

  // Standard binary-tree Huffman construction with iterative weight clamping for max_bits
  let mut min_clamp = 1
  let mut ok = false
  while !ok {
    let total_nodes = 2 * n
    let weight = FixedArray::make(total_nodes, 0)
    let parent = FixedArray::make(total_nodes, -1)
    let active = FixedArray::make(total_nodes, false)

    for i = 0; i < n; i = i + 1 {
      let f = freqs[syms[i]]
      weight[i] = if f < min_clamp { min_clamp } else { f }
      active[i] = true
    }

    let mut next_node = n
    let mut remaining = n
    while remaining > 1 {
      // Find two smallest active nodes
      let mut m1 = -1
      let mut m2 = -1
      for i = 0; i < next_node; i = i + 1 {
        if active[i] {
          if m1 == -1 || weight[i] < weight[m1] {
            m2 = m1
            m1 = i
          } else if m2 == -1 || weight[i] < weight[m2] {
            m2 = i
          }
        }
      }
      active[m1] = false
      active[m2] = false
      parent[m1] = next_node
      parent[m2] = next_node
      weight[next_node] = weight[m1] + weight[m2]
      active[next_node] = true
      next_node = next_node + 1
      remaining = remaining - 1
    }

    // Compute depths
    let mut max_d = 0
    for i = 0; i < n; i = i + 1 {
      let mut d = 0
      let mut cur = i
      while parent[cur] != -1 {
        d = d + 1
        cur = parent[cur]
      }
      lens[syms[i]] = d
      if d > max_d {
        max_d = d
      }
    }

    if max_d <= max_bits {
      ok = true
    } else {
      // Raise floor weight to flatten deep unbalanced branches cleanly
      min_clamp = min_clamp * 2 + 1
    }
  }
  lens
}

fn PrefixEncoder::from_lengths(lens : FixedArray[Int], alphabet_size : Int) -> PrefixEncoder {
  let codes = FixedArray::make(alphabet_size, 0)
  let bl_count = FixedArray::make(17, 0)
  let mut active_cnt = 0
  for s = 0; s < alphabet_size; s = s + 1 {
    let l = lens[s]
    if l > 0 {
      bl_count[l] = bl_count[l] + 1
      active_cnt = active_cnt + 1
    }
  }
  if active_cnt <= 1 {
    // RFC 7932 single-symbol prefix code consumes 0 bits
    let out_lens = FixedArray::make(alphabet_size, 0)
    return { codes, lens: out_lens }
  }
  let next_code = FixedArray::make(17, 0)
  let mut code = 0
  for bits = 1; bits <= 15; bits = bits + 1 {
    code = (code + bl_count[bits - 1]) << 1
    next_code[bits] = code
  }
  for s = 0; s < alphabet_size; s = s + 1 {
    let l = lens[s]
    if l > 0 {
      codes[s] = reverse_bits(next_code[l], l)
      next_code[l] = next_code[l] + 1
    }
  }
  { codes, lens }
}

fn PrefixEncoder::write_symbol(self : PrefixEncoder, bw : BitWriter, sym : Int) -> Unit {
  let l = self.lens[sym]
  if l > 0 {
    bw.write_bits(l, self.codes[sym])
  }
}

/// Writes an RFC 7932 prefix code header (simple if <= 4 symbols, complex otherwise)
/// and returns the matching canonical PrefixEncoder!
fn write_prefix_code(
  bw : BitWriter,
  freqs : FixedArray[Int],
  alphabet_size : Int
) -> PrefixEncoder {
  let syms : Array[Int] = []
  for s = 0; s < alphabet_size; s = s + 1 {
    if freqs[s] > 0 {
      syms.push(s)
    }
  }
  let n = syms.length()
  let sym_bits = log2_ceil(alphabet_size)

  if n == 0 {
    // Simple 1-symbol tree with symbol 0
    bw.write_bits(2, 1)
    bw.write_bits(2, 0)
    bw.write_bits(sym_bits, 0)
    let lens = FixedArray::make(alphabet_size, 0)
    return PrefixEncoder::from_lengths(lens, alphabet_size)
  }

  if n <= 4 {
    // RFC 7932 Section 3.4: Simple Prefix Code
    // Sort symbols ascending first; for n==3 pick the most frequent as s0 and keep s1 < s2.
    if n == 3 {
      let mut best = 0
      if freqs[syms[1]] > freqs[syms[best]] { best = 1 }
      if freqs[syms[2]] > freqs[syms[best]] { best = 2 }
      if best != 0 {
        let tmp = syms[0]
        syms[0] = syms[best]
        syms[best] = tmp
      }
      if syms[1] > syms[2] {
        let tmp = syms[1]
        syms[1] = syms[2]
        syms[2] = tmp
      }
    }
    bw.write_bits(2, 1) // simple prefix code marker
    bw.write_bits(2, n - 1)
    for i = 0; i < n; i = i + 1 {
      bw.write_bits(sym_bits, syms[i])
    }
    let codes = FixedArray::make(alphabet_size, 0)
    let lens = FixedArray::make(alphabet_size, 0)
    if n == 1 {
      lens[syms[0]] = 0
      codes[syms[0]] = 0
    } else if n == 2 {
      lens[syms[0]] = 1; codes[syms[0]] = 0
      lens[syms[1]] = 1; codes[syms[1]] = 1
    } else if n == 3 {
      lens[syms[0]] = 1; codes[syms[0]] = 0
      lens[syms[1]] = 2; codes[syms[1]] = 1 // LSB-first 01 (MSB 10)
      lens[syms[2]] = 2; codes[syms[2]] = 3 // 11
    } else {
      bw.write_bits(1, 0) // tree_select = 0: all length 2 (s0 < s1 < s2 < s3)
      lens[syms[0]] = 2; codes[syms[0]] = 0 // 00
      lens[syms[1]] = 2; codes[syms[1]] = 2 // LSB-first 10 (MSB 01)
      lens[syms[2]] = 2; codes[syms[2]] = 1 // LSB-first 01 (MSB 10)
      lens[syms[3]] = 2; codes[syms[3]] = 3 // 11
    }
    return { codes, lens }
  }

  // RFC 7932 Section 3.5: Complex Prefix Code
  let lens = build_code_lengths(freqs, alphabet_size, 15)

  // RLE-encode `lens` using code-length symbols 0..15, 16 (repeat prev), 17 (repeat zero)
  let rle_syms : Array[Int] = []
  let rle_extra : Array[Int] = []
  let rle_ebits : Array[Int] = []

  // Trim trailing zeros
  let mut last_nz = alphabet_size - 1
  while last_nz > 0 && lens[last_nz] == 0 {
    last_nz = last_nz - 1
  }
  let mut i = 0
  while i <= last_nz {
    let l = lens[i]
    if l == 0 {
      let mut run = 1
      while i + run <= last_nz && lens[i + run] == 0 {
        run = run + 1
      }
      if run >= 3 {
        // Exact RFC 7932 bijective base-8 repeat-zero encoding (symbol 17 + 3 extra bits)
        let digits : Array[Int] = []
        let mut x = run - 2
        while x > 0 {
          let d = ((x - 1) & 7) + 1
          digits.push(d - 1)
          x = (x - d) >> 3
        }
        for k = digits.length() - 1; k >= 0; k = k - 1 {
          rle_syms.push(17)
          rle_extra.push(digits[k])
          rle_ebits.push(3)
        }
      } else {
        for k = 0; k < run; k = k + 1 {
          rle_syms.push(0)
          rle_extra.push(0)
          rle_ebits.push(0)
        }
      }
      i = i + run
    } else {
      rle_syms.push(l)
      rle_extra.push(0)
      rle_ebits.push(0)
      i = i + 1
    }
  }

  // Count frequencies of code-length symbols (0..17)
  let cl_freqs = FixedArray::make(18, 0)
  for k = 0; k < rle_syms.length(); k = k + 1 {
    cl_freqs[rle_syms[k]] = cl_freqs[rle_syms[k]] + 1
  }

  let cl_lens = build_code_lengths(cl_freqs, 18, 5)
  // Count non-zero code-length-code-lengths
  let mut cl_nz = 0
  for k = 0; k < 18; k = k + 1 {
    if cl_lens[k] > 0 {
      cl_nz = cl_nz + 1
    }
  }
  if cl_nz == 1 {
    // Ensure Kraft sum == 32 for complex code-length tree if only 1 symbol present
    for k = 0; k < 18; k = k + 1 {
      if cl_lens[k] > 0 {
        cl_lens[k] = 1
      }
    }
  }
  let cl_enc = PrefixEncoder::from_lengths(cl_lens, 18)

  // Write HSKIP = 0 (2 bits = 0)
  bw.write_bits(2, 0)

  // Write code-length-code-lengths in k_cl_order until Kraft space == 0 or all 18 written
  let mut space = 32
  for k = 0; k < 18 && space > 0; k = k + 1 {
    let sym = k_cl_order[k]
    let v = cl_lens[sym]
    bw.write_bits(k_cl_enc_len[v], k_cl_enc_bits[v])
    if v != 0 {
      space = space - (32 >> v)
    }
  }

  // Write the RLE-encoded symbol code lengths
  for k = 0; k < rle_syms.length(); k = k + 1 {
    if cl_nz > 1 {
      cl_enc.write_symbol(bw, rle_syms[k])
    }
    if rle_ebits[k] > 0 {
      bw.write_bits(rle_ebits[k], rle_extra[k])
    }
  }

  PrefixEncoder::from_lengths(lens, alphabet_size)
}

/// Fast table-based canonical Huffman decoder (direct 15-bit LUT for 1-step O(1) decode
/// or compact 8-bit root + max-bit fallback). Using 9-bit root + linear/sorted fallback
/// keeps memory tiny and decoding blazing fast!
priv struct PrefixDecoder {
  single_sym : Int // >= 0 if 1-symbol tree (0 bits consumed)
  root_sym : FixedArray[Int] // 512 entries (9-bit root)
  root_len : FixedArray[Int] // 0 means > 9 bits -> use slow table
  // Canonical decode tables for lengths 1..15
  count : FixedArray[Int]
  first_code : FixedArray[Int]
  first_sym : FixedArray[Int]
  symbols : FixedArray[Int]
}

fn PrefixDecoder::from_lengths(lens : FixedArray[Int], alphabet_size : Int) -> PrefixDecoder {
  let root_sym = FixedArray::make(512, 0)
  let root_len = FixedArray::make(512, 0)
  let count = FixedArray::make(17, 0)
  let first_code = FixedArray::make(17, 0)
  let first_sym = FixedArray::make(17, 0)

  let mut total_syms = 0
  let mut only_sym = -1
  for s = 0; s < alphabet_size; s = s + 1 {
    let l = lens[s]
    if l > 0 {
      count[l] = count[l] + 1
      total_syms = total_syms + 1
      only_sym = s
    }
  }

  if total_syms == 0 {
    return {
      single_sym: 0,
      root_sym,
      root_len,
      count,
      first_code,
      first_sym,
      symbols: FixedArray::make(1, 0),
    }
  }
  if total_syms == 1 {
    return {
      single_sym: only_sym,
      root_sym,
      root_len,
      count,
      first_code,
      first_sym,
      symbols: FixedArray::make(1, only_sym),
    }
  }

  let symbols = FixedArray::make(total_syms, 0)
  let offsets = FixedArray::make(17, 0)
  let mut off = 0
  let mut code = 0
  for bits = 1; bits <= 15; bits = bits + 1 {
    code = (code + count[bits - 1]) << 1
    first_code[bits] = code
    first_sym[bits] = off
    offsets[bits] = off
    off = off + count[bits]
  }

  let next_code = FixedArray::make(17, 0)
  for bits = 1; bits <= 15; bits = bits + 1 {
    next_code[bits] = first_code[bits]
  }

  for s = 0; s < alphabet_size; s = s + 1 {
    let l = lens[s]
    if l > 0 {
      symbols[offsets[l]] = s
      offsets[l] = offsets[l] + 1
      let c = next_code[l]
      next_code[l] = c + 1
      if l <= 9 {
        let rev = reverse_bits(c, l)
        let step = 1 << l
        let mut idx = rev
        while idx < 512 {
          root_sym[idx] = s
          root_len[idx] = l
          idx = idx + step
        }
      }
    }
  }

  { single_sym: -1, root_sym, root_len, count, first_code, first_sym, symbols }
}

fn PrefixDecoder::from_simple(syms : FixedArray[Int], nsym : Int, tree_select : Int) -> PrefixDecoder {
  let root_sym = FixedArray::make(512, 0)
  let root_len = FixedArray::make(512, 0)
  let count = FixedArray::make(17, 0)
  let first_code = FixedArray::make(17, 0)
  let first_sym = FixedArray::make(17, 0)
  let symbols = FixedArray::make(4, 0)

  if nsym == 1 {
    return {
      single_sym: syms[0],
      root_sym,
      root_len,
      count,
      first_code,
      first_sym,
      symbols,
    }
  }

  // RFC 7932 Section 3.4: sort equal-length symbol groups ascending
  let s = FixedArray::make(4, 0)
  for i = 0; i < nsym; i = i + 1 {
    s[i] = syms[i]
  }
  if nsym == 2 {
    if s[0] > s[1] {
      let t = s[0]; s[0] = s[1]; s[1] = t
    }
  } else if nsym == 3 {
    if s[1] > s[2] {
      let t = s[1]; s[1] = s[2]; s[2] = t
    }
  } else if nsym == 4 {
    if tree_select == 0 {
      for i = 0; i < 4; i = i + 1 {
        for j = i + 1; j < 4; j = j + 1 {
          if s[j] < s[i] {
            let t = s[i]; s[i] = s[j]; s[j] = t
          }
        }
      }
    } else {
      if s[2] > s[3] {
        let t = s[2]; s[2] = s[3]; s[3] = t
      }
    }
  }

  // Assign exact simple-tree codes directly into the 9-bit root table
  let codes = FixedArray::make(4, 0)
  let blens = FixedArray::make(4, 0)
  if nsym == 2 {
    codes[0] = 0; blens[0] = 1
    codes[1] = 1; blens[1] = 1
  } else if nsym == 3 {
    codes[0] = 0; blens[0] = 1
    codes[1] = 1; blens[1] = 2 // LSB-first 01 -> MSB 10
    codes[2] = 3; blens[2] = 2 // 11
  } else {
    if tree_select == 0 {
      codes[0] = 0; blens[0] = 2 // 00
      codes[1] = 2; blens[1] = 2 // LSB 10 -> MSB 01
      codes[2] = 1; blens[2] = 2 // LSB 01 -> MSB 10
      codes[3] = 3; blens[3] = 2 // 11
    } else {
      codes[0] = 0; blens[0] = 1 // 0
      codes[1] = 1; blens[1] = 2 // LSB 01 -> MSB 10
      codes[2] = 3; blens[2] = 3 // LSB 011 -> MSB 110
      codes[3] = 7; blens[3] = 3 // 111
    }
  }

  for i = 0; i < nsym; i = i + 1 {
    let l = blens[i]
    let step = 1 << l
    let mut idx = codes[i]
    while idx < 512 {
      root_sym[idx] = s[i]
      root_len[idx] = l
      idx = idx + step
    }
  }

  { single_sym: -1, root_sym, root_len, count, first_code, first_sym, symbols }
}

fn PrefixDecoder::decode(self : PrefixDecoder, br : BitReader) -> Int {
  if self.single_sym >= 0 {
    return self.single_sym
  }
  let peek = br.peek_bits(9)
  let l = self.root_len[peek]
  if l > 0 {
    br.drop_bits(l)
    return self.root_sym[peek]
  }
  // Slow path for codes of length 10..15 bits (canonical bit-by-bit MSB accumulation)
  let mut code = 0
  for bits = 1; bits <= 15; bits = bits + 1 {
    code = (code << 1) | br.read_bits(1)
    let cnt = self.count[bits]
    if cnt > 0 && code >= self.first_code[bits] && code < self.first_code[bits] + cnt {
      return self.symbols[self.first_sym[bits] + (code - self.first_code[bits])]
    }
  }
  -1
}

/// Reads an RFC 7932 prefix code from `br` for given `alphabet_size`.
fn read_prefix_code(br : BitReader, alphabet_size : Int) -> PrefixDecoder {
  let hskip = br.read_bits(2)
  if hskip == 1 {
    // Simple prefix code
    let nsym = br.read_bits(2) + 1
    let sym_bits = log2_ceil(alphabet_size)
    let syms = FixedArray::make(4, 0)
    for i = 0; i < nsym; i = i + 1 {
      syms[i] = br.read_bits(sym_bits)
    }
    let tree_select = if nsym == 4 { br.read_bits(1) } else { 0 }
    return PrefixDecoder::from_simple(syms, nsym, tree_select)
  }

  // Complex prefix code
  let cl_lens = FixedArray::make(18, 0)
  let mut space = 32
  let mut num_cl_syms = 0
  let mut single_cl = 0
  for i = hskip; i < 18 && space > 0; i = i + 1 {
    let peek4 = br.peek_bits(4)
    let nbits = k_cl_prefix_len[peek4]
    let v = k_cl_prefix_val[peek4]
    br.drop_bits(nbits)
    let sym = k_cl_order[i]
    cl_lens[sym] = v
    if v != 0 {
      space = space - (32 >> v)
      num_cl_syms = num_cl_syms + 1
      single_cl = sym
    }
  }

  let cl_dec = if num_cl_syms == 1 {
    let s = FixedArray::make(4, 0)
    s[0] = single_cl
    PrefixDecoder::from_simple(s, 1, 0)
  } else {
    PrefixDecoder::from_lengths(cl_lens, 18)
  }

  let sym_lens = FixedArray::make(alphabet_size, 0)
  let mut sym = 0
  let mut prev_len = 8
  let mut repeat = 0
  let mut repeat_code_len = 0
  let mut rem_space = 32768

  while sym < alphabet_size && rem_space > 0 {
    let code_len = cl_dec.decode(br)
    if code_len < 16 {
      repeat = 0
      sym_lens[sym] = code_len
      sym = sym + 1
      if code_len != 0 {
        prev_len = code_len
        rem_space = rem_space - (32768 >> code_len)
      }
    } else {
      let extra_bits = code_len - 14 // 2 for 16, 3 for 17
      let new_len = if code_len == 16 { prev_len } else { 0 }
      if repeat_code_len != new_len {
        repeat = 0
        repeat_code_len = new_len
      }
      let old_repeat = repeat
      if repeat > 0 {
        repeat = (repeat - 2) << extra_bits
      }
      repeat = repeat + br.read_bits(extra_bits) + 3
      let delta = repeat - old_repeat
      for k = 0; k < delta && sym < alphabet_size; k = k + 1 {
        sym_lens[sym] = new_len
        sym = sym + 1
      }
      if new_len != 0 {
        rem_space = rem_space - delta * (32768 >> new_len)
      }
    }
  }

  PrefixDecoder::from_lengths(sym_lens, alphabet_size)
}
