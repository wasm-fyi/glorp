/// FastPFOR Patched Frame-of-Reference posting-list codec with
/// 128-int bit-packed blocks, per-page exception pools, and VByte tail.

const BLOCK_SIZE : Int = 128
const PAGE_BLOCKS : Int = 16 // 2048 ints per page

pub struct BlockMeta {
  base_bit : Int
  max_bit : Int
  exc_count : Int
  word_offset : Int
}

pub struct FastPforPage {
  block_count : Int
  metas : Array[BlockMeta]
  packed_words : Array[UInt]
  exc_positions : Array[Int] // 0..127 per exception
  exc_high_words : Array[UInt] // packed (max_bit - base_bit) high bits per block
  exc_high_offsets : Array[Int]
}

pub struct FastPforStream {
  total_len : Int
  use_delta : Bool
  pages : Array[FastPforPage]
  vbyte_tail : Array[Byte]
}

fn bit_width_u32(v : UInt) -> Int {
  if v == 0U {
    0
  } else {
    let mut w = 0
    let mut x = v
    if (x & 0xFFFF0000U) != 0U {
      w = w + 16
      x = x >> 16
    }
    if (x & 0xFF00U) != 0U {
      w = w + 8
      x = x >> 8
    }
    if (x & 0xF0U) != 0U {
      w = w + 4
      x = x >> 4
    }
    if (x & 0xCU) != 0U {
      w = w + 2
      x = x >> 2
    }
    if (x & 0x2U) != 0U {
      w = w + 1
      x = x >> 1
    }
    if x != 0U {
      w = w + 1
    }
    w
  }
}

fn choose_best_bits(vals : FixedArray[UInt]) -> (Int, Int, Int) {
  let hist : FixedArray[Int] = FixedArray::make(33, 0)
  let mut max_bit = 0
  for i = 0; i < BLOCK_SIZE; i = i + 1 {
    let bw = bit_width_u32(vals[i])
    hist[bw] = hist[bw] + 1
    if bw > max_bit {
      max_bit = bw
    }
  }
  if max_bit == 0 {
    return (0, 0, 0)
  }

  let mut best_bit = max_bit
  let mut best_cost = BLOCK_SIZE * max_bit
  let mut exc_count = 0

  // Scan candidate base_bit downward from max_bit - 1 to 0
  for b = max_bit - 1; b >= 0; b = b - 1 {
    exc_count = exc_count + hist[b + 1]
    // Cost in bits: 128*b + 8*exc_count (positions) + exc_count*(max_bit - b) + 16 overhead
    let cost = BLOCK_SIZE * b + exc_count * (8 + (max_bit - b)) + 16
    if cost < best_cost {
      best_cost = cost
      best_bit = b
    }
  }

  let mut final_exc = 0
  for b = best_bit + 1; b <= max_bit; b = b + 1 {
    final_exc = final_exc + hist[b]
  }
  (best_bit, max_bit, final_exc)
}

fn pack_bits(
  vals : FixedArray[UInt],
  count : Int,
  bit : Int,
  out : Array[UInt],
) -> Unit {
  if bit <= 0 {
    return
  }
  let mask : UInt = if bit >= 32 { 0xFFFFFFFFU } else { (1U << bit) - 1U }
  let mut acc = 0U
  let mut bit_pos = 0
  for i = 0; i < count; i = i + 1 {
    let v = vals[i] & mask
    acc = acc | (v << bit_pos)
    if bit_pos + bit >= 32 {
      out.push(acc)
      let shift = 32 - bit_pos
      acc = if shift < 32 { v >> shift } else { 0U }
      bit_pos = bit_pos + bit - 32
    } else {
      bit_pos = bit_pos + bit
    }
  }
  if bit_pos > 0 {
    out.push(acc)
  }
}

fn unpack_bits(
  src : Array[UInt],
  word_offset : Int,
  count : Int,
  bit : Int,
  out : FixedArray[UInt],
) -> Unit {
  if bit <= 0 {
    for i = 0; i < count; i = i + 1 {
      out[i] = 0U
    }
    return
  }
  let mask : UInt = if bit >= 32 { 0xFFFFFFFFU } else { (1U << bit) - 1U }
  let mut idx = word_offset
  let mut cur = src[idx]
  let mut bit_pos = 0
  for i = 0; i < count; i = i + 1 {
    let mut v = cur >> bit_pos
    if bit_pos + bit > 32 {
      idx = idx + 1
      cur = src[idx]
      let shift = 32 - bit_pos
      v = v | (cur << shift)
      bit_pos = bit_pos + bit - 32
    } else if bit_pos + bit == 32 {
      if i + 1 < count {
        idx = idx + 1
        cur = src[idx]
      }
      bit_pos = 0
    } else {
      bit_pos = bit_pos + bit
    }
    out[i] = v & mask
  }
}

fn encode_vbyte(vals : Array[UInt], start : Int, len : Int, out : Array[Byte]) -> Unit {
  for i = 0; i < len; i = i + 1 {
    let mut v = vals[start + i]
    while v >= 0x80U {
      out.push(((v & 0x7FU) | 0x80U).to_byte())
      v = v >> 7
    }
    out.push((v & 0x7FU).to_byte())
  }
}

fn decode_vbyte(src : Array[Byte], count : Int, out : Array[UInt]) -> Unit {
  let mut pos = 0
  for _i = 0; _i < count; _i = _i + 1 {
    let mut val = 0U
    let mut shift = 0
    while pos < src.length() {
      let b = src[pos].to_int().reinterpret_as_uint()
      pos = pos + 1
      val = val | ((b & 0x7FU) << shift)
      if (b & 0x80U) == 0U {
        break
      }
      shift = shift + 7
    }
    out.push(val)
  }
}

pub fn encode_fastpfor(input : Array[UInt], use_delta : Bool) -> FastPforStream {
  let n = input.length()
  let work : Array[UInt] = Array::make(n, 0U)
  if use_delta {
    let mut prev = 0U
    for i = 0; i < n; i = i + 1 {
      work[i] = input[i] - prev
      prev = input[i]
    }
  } else {
    for i = 0; i < n; i = i + 1 {
      work[i] = input[i]
    }
  }

  let total_blocks = n / BLOCK_SIZE
  let pages : Array[FastPforPage] = []
  let block_buf : FixedArray[UInt] = FixedArray::make(BLOCK_SIZE, 0U)
  let exc_buf : FixedArray[UInt] = FixedArray::make(BLOCK_SIZE, 0U)

  let mut blk_idx = 0
  while blk_idx < total_blocks {
    let page_blks = if blk_idx + PAGE_BLOCKS <= total_blocks {
      PAGE_BLOCKS
    } else {
      total_blocks - blk_idx
    }
    let metas : Array[BlockMeta] = []
    let packed_words : Array[UInt] = []
    let exc_positions : Array[Int] = []
    let exc_high_words : Array[UInt] = []
    let exc_high_offsets : Array[Int] = []

    for b = 0; b < page_blks; b = b + 1 {
      let base = (blk_idx + b) * BLOCK_SIZE
      for i = 0; i < BLOCK_SIZE; i = i + 1 {
        block_buf[i] = work[base + i]
      }
      let (base_bit, max_bit, _est_exc) = choose_best_bits(block_buf)
      let word_off = packed_words.length()
      pack_bits(block_buf, BLOCK_SIZE, base_bit, packed_words)

      let mut exc_cnt = 0
      if max_bit > base_bit {
        let low_mask : UInt = if base_bit >= 32 {
          0xFFFFFFFFU
        } else {
          (1U << base_bit) - 1U
        }
        for i = 0; i < BLOCK_SIZE; i = i + 1 {
          if block_buf[i] > low_mask {
            exc_positions.push(i)
            exc_buf[exc_cnt] = block_buf[i] >> base_bit
            exc_cnt = exc_cnt + 1
          }
        }
      }

      exc_high_offsets.push(exc_high_words.length())
      if exc_cnt > 0 {
        pack_bits(exc_buf, exc_cnt, max_bit - base_bit, exc_high_words)
      }

      metas.push({
        base_bit,
        max_bit,
        exc_count: exc_cnt,
        word_offset: word_off,
      })
    }

    pages.push({
      block_count: page_blks,
      metas,
      packed_words,
      exc_positions,
      exc_high_words,
      exc_high_offsets,
    })
    blk_idx = blk_idx + page_blks
  }

  let tail_start = total_blocks * BLOCK_SIZE
  let vbyte_tail : Array[Byte] = []
  if tail_start < n {
    encode_vbyte(work, tail_start, n - tail_start, vbyte_tail)
  }

  { total_len: n, use_delta, pages, vbyte_tail }
}

pub fn decode_fastpfor(stream : FastPforStream) -> Array[UInt] {
  let out : Array[UInt] = Array::new(capacity=stream.total_len)
  let block_buf : FixedArray[UInt] = FixedArray::make(BLOCK_SIZE, 0U)
  let exc_buf : FixedArray[UInt] = FixedArray::make(BLOCK_SIZE, 0U)

  for p = 0; p < stream.pages.length(); p = p + 1 {
    let page = stream.pages[p]
    let mut exc_pos_cursor = 0
    for b = 0; b < page.block_count; b = b + 1 {
      let m = page.metas[b]
      unpack_bits(
        page.packed_words,
        m.word_offset,
        BLOCK_SIZE,
        m.base_bit,
        block_buf,
      )
      if m.exc_count > 0 {
        let high_w = m.max_bit - m.base_bit
        unpack_bits(
          page.exc_high_words,
          page.exc_high_offsets[b],
          m.exc_count,
          high_w,
          exc_buf,
        )
        for e = 0; e < m.exc_count; e = e + 1 {
          let pos = page.exc_positions[exc_pos_cursor + e]
          block_buf[pos] = block_buf[pos] | (exc_buf[e] << m.base_bit)
        }
        exc_pos_cursor = exc_pos_cursor + m.exc_count
      }
      for i = 0; i < BLOCK_SIZE; i = i + 1 {
        out.push(block_buf[i])
      }
    }
  }

  let tail_count = stream.total_len - out.length()
  if tail_count > 0 {
    decode_vbyte(stream.vbyte_tail, tail_count, out)
  }

  if stream.use_delta {
    let mut acc = 0U
    for i = 0; i < out.length(); i = i + 1 {
      acc = acc + out[i]
      out[i] = acc
    }
  }
  out
}
