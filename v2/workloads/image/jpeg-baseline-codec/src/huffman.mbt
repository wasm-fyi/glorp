/// Canonical ITU-T T.81 DHT Huffman encoder and decoder tables.

pub struct HuffEncTable {
  codes : FixedArray[Int]
  lens : FixedArray[Int]
}

pub struct HuffDecTable {
  mincode : FixedArray[Int]
  maxcode : FixedArray[Int]
  valptr : FixedArray[Int]
  vals : FixedArray[Int]
  fast_sym : FixedArray[Int]
  fast_len : FixedArray[Int]
}

pub fn build_huff_enc(
  bits : FixedArray[Int],
  vals : FixedArray[Int]
) -> HuffEncTable {
  let codes = FixedArray::make(256, 0)
  let lens = FixedArray::make(256, 0)
  let huffsize = FixedArray::make(257, 0)
  let huffcode = FixedArray::make(257, 0)

  // Annex C.2: Generate size table
  let mut p = 0
  for l = 1; l <= 16; l = l + 1 {
    let cnt = bits[l - 1]
    for _j = 0; _j < cnt; _j = _j + 1 {
      huffsize[p] = l
      p = p + 1
    }
  }
  huffsize[p] = 0
  let lastp = p

  // Annex C.2: Generate canonical codes
  let mut code = 0
  let mut si = huffsize[0]
  p = 0
  while huffsize[p] != 0 {
    while huffsize[p] == si {
      huffcode[p] = code
      code = code + 1
      p = p + 1
    }
    code = code << 1
    si = si + 1
  }

  // Order by symbol value
  for i = 0; i < lastp; i = i + 1 {
    let sym = vals[i] & 0xFF
    codes[sym] = huffcode[i]
    lens[sym] = huffsize[i]
  }

  { codes, lens }
}

pub fn build_huff_dec(
  bits : FixedArray[Int],
  vals : FixedArray[Int]
) -> HuffDecTable {
  let mincode = FixedArray::make(17, 0)
  let maxcode = FixedArray::make(17, -1)
  let valptr = FixedArray::make(17, 0)
  let fast_sym = FixedArray::make(256, 0)
  let fast_len = FixedArray::make(256, 0)

  let mut code = 0
  let mut p = 0
  for l = 1; l <= 16; l = l + 1 {
    let cnt = bits[l - 1]
    if cnt == 0 {
      maxcode[l] = -1
    } else {
      valptr[l] = p
      mincode[l] = code
      p = p + cnt
      code = code + cnt
      maxcode[l] = code - 1
    }
    code = code << 1
  }

  // Populate 8-bit fast lookup table
  let enc = build_huff_enc(bits, vals)
  for k = 0; k < vals.length(); k = k + 1 {
    let sym = vals[k] & 0xFF
    let l = enc.lens[sym]
    if l > 0 && l <= 8 {
      let c = enc.codes[sym]
      let shift = 8 - l
      let base = c << shift
      let span = 1 << shift
      for s = 0; s < span; s = s + 1 {
        fast_sym[base + s] = sym
        fast_len[base + s] = l
      }
    }
  }

  let copied_vals = FixedArray::make(vals.length(), 0)
  for i = 0; i < vals.length(); i = i + 1 {
    copied_vals[i] = vals[i]
  }

  { mincode, maxcode, valptr, vals: copied_vals, fast_sym, fast_len }
}

pub fn bit_category(val : Int) -> (Int, Int) {
  let abs_v = if val < 0 { -val } else { val }
  let mut nbits = 0
  let mut tmp = abs_v
  while tmp > 0 {
    nbits = nbits + 1
    tmp = tmp >> 1
  }
  let bits_val = if val < 0 { val + (1 << nbits) - 1 } else { val }
  (nbits, bits_val)
}

pub fn extend_sign(v : Int, nbits : Int) -> Int {
  if nbits == 0 {
    0
  } else {
    let vt = 1 << (nbits - 1)
    if v < vt {
      v + (-1 << nbits) + 1
    } else {
      v
    }
  }
}
