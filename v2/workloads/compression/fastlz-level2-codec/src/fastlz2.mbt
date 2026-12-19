// FastLZ Level-2 extended-distance LZ77 block codec
// Uses an 8192-entry offset hash table, 16-bit far-distance escape tokens,
// and bulk-memory (blit_to -> memory.copy) for literals and non-overlapping matches.

let hash_log : Int = 13
let hash_size : Int = 1 << hash_log // 8192
let hash_mask : Int = hash_size - 1
let max_l2_distance : Int = 8191
let max_far_distance : Int = 65535 + max_l2_distance - 1

fn read_u24(buf : FixedArray[Byte], pos : Int) -> UInt {
  buf[pos].to_uint() |
  (buf[pos + 1].to_uint() << 8) |
  (buf[pos + 2].to_uint() << 16)
}

fn fastlz_hash(v : UInt) -> Int {
  let mut h = (v * 2654435761U) >> (32 - hash_log)
  h = h ^ (v & 0xFFU)
  (h.reinterpret_as_int()) & hash_mask
}

fn flush_literals(
  input : FixedArray[Byte],
  lit_start : Int,
  lit_len : Int,
  out : FixedArray[Byte],
  op_start : Int,
  is_first : Bool
) -> (Int, Bool) {
  let mut op = op_start
  let mut pos = lit_start
  let mut rem = lit_len
  let mut first = is_first
  while rem > 0 {
    let chunk = if rem > 32 { 32 } else { rem }
    let tag = (chunk - 1) | (if first { 32 } else { 0 })
    out[op] = tag.to_byte()
    op = op + 1
    input.blit_to(out, len=chunk, src_offset=pos, dst_offset=op)
    op = op + chunk
    pos = pos + chunk
    rem = rem - chunk
    first = false
  }
  (op, first)
}

pub fn fastlz2_compress(
  input : FixedArray[Byte],
  len : Int,
  out : FixedArray[Byte]
) -> Int {
  if len <= 0 {
    return 0
  }
  let htab : FixedArray[Int] = FixedArray::make(hash_size, -1)
  let mut ip = 0
  let ip_limit = len - 13
  let mut op = 0
  let mut anchor = 0
  let mut is_first = true

  // Seed initial hash positions
  if len > 4 {
    htab[fastlz_hash(read_u24(input, 0))] = 0
    ip = 2
  } else {
    let (new_op, _) = flush_literals(input, 0, len, out, 0, true)
    return new_op
  }

  while ip < ip_limit {
    let seq = read_u24(input, ip)
    let h = fastlz_hash(seq)
    let ref_pos = htab[h]
    htab[h] = ip

    let distance = ip - ref_pos
    if ref_pos >= 0 &&
      distance >= 1 &&
      distance <= max_far_distance &&
      read_u24(input, ref_pos) == seq {
      // Extend match forward
      let mut match_len = 3
      let max_match = len - 4 - ip
      while match_len < max_match &&
        input[ref_pos + match_len] == input[ip + match_len] {
        match_len = match_len + 1
      }

      // Emit pending literals before match
      let lit_len = ip - anchor
      if lit_len > 0 {
        let (next_op, next_first) = flush_literals(
          input,
          anchor,
          lit_len,
          out,
          op,
          is_first,
        )
        op = next_op
        is_first = next_first
      } else if is_first {
        // Ensure first byte carries level-2 marker when stream starts with a match
        // (Emit a 1-byte literal header wouldn't happen since ip starts at 2, anchor=0)
        is_first = false
      }

      // Encode FastLZ level-2 match token
      let len_code = match_len - 2 // >= 1
      let ofs = distance - 1
      if ofs < max_l2_distance {
        if len_code < 7 {
          out[op] = ((len_code << 5) | (ofs >> 8)).to_byte()
          out[op + 1] = (ofs & 0xFF).to_byte()
          op = op + 2
        } else {
          out[op] = ((7 << 5) | (ofs >> 8)).to_byte()
          op = op + 1
          let mut extra = len_code - 7
          while extra >= 255 {
            out[op] = b'\xFF'
            op = op + 1
            extra = extra - 255
          }
          out[op] = extra.to_byte()
          out[op + 1] = (ofs & 0xFF).to_byte()
          op = op + 2
        }
      } else {
        // Far distance >= 8191: encode sentinel (31, 255) + 16-bit extended distance
        let far_ofs = ofs - max_l2_distance
        if len_code < 7 {
          out[op] = ((len_code << 5) | 31).to_byte()
          op = op + 1
        } else {
          out[op] = ((7 << 5) | 31).to_byte()
          op = op + 1
          let mut extra = len_code - 7
          while extra >= 255 {
            out[op] = b'\xFF'
            op = op + 1
            extra = extra - 255
          }
          out[op] = extra.to_byte()
          op = op + 1
        }
        out[op] = b'\xFF'
        out[op + 1] = ((far_ofs >> 8) & 0xFF).to_byte()
        out[op + 2] = (far_ofs & 0xFF).to_byte()
        op = op + 3
      }

      ip = ip + match_len
      anchor = ip
      // Update hash at match end boundary for denser chaining
      if ip < ip_limit {
        htab[fastlz_hash(read_u24(input, ip - 2))] = ip - 2
      }
    } else {
      ip = ip + 1
    }
  }

  let tail_len = len - anchor
  if tail_len > 0 {
    let (next_op, _) = flush_literals(input, anchor, tail_len, out, op, is_first)
    op = next_op
  }
  op
}

pub fn fastlz2_decompress(
  input : FixedArray[Byte],
  in_len : Int,
  out : FixedArray[Byte],
  max_out : Int
) -> Int {
  if in_len <= 0 {
    return 0
  }
  let mut ip = 0
  let mut op = 0
  let mut ctrl = input[ip].to_int() & 31
  ip = ip + 1

  while true {
    let tag_len = ctrl >> 5
    if tag_len == 0 {
      // Literal run of (ctrl + 1) bytes
      let lit_len = (ctrl & 31) + 1
      if ip + lit_len > in_len || op + lit_len > max_out {
        return -1
      }
      input.blit_to(out, len=lit_len, src_offset=ip, dst_offset=op)
      ip = ip + lit_len
      op = op + lit_len
    } else {
      // Match token
      let mut mlen = tag_len + 2
      let hi = ctrl & 31
      let mut ofs = hi << 8
      if tag_len == 7 {
        while ip < in_len {
          let ext = input[ip].to_int()
          ip = ip + 1
          mlen = mlen + ext
          if ext != 255 {
            break
          }
        }
      }
      if ip >= in_len {
        return -1
      }
      let lo = input[ip].to_int()
      ip = ip + 1
      ofs = ofs + lo
      if lo == 255 && hi == 31 {
        if ip + 2 > in_len {
          return -1
        }
        let far_hi = input[ip].to_int()
        let far_lo = input[ip + 1].to_int()
        ip = ip + 2
        ofs = ((far_hi << 8) | far_lo) + max_l2_distance
      }
      let ref_pos = op - ofs - 1
      if ref_pos < 0 || op + mlen > max_out {
        return -1
      }
      if ofs + 1 >= mlen {
        // Non-overlapping match: fast bulk-memory copy
        out.blit_to(out, len=mlen, src_offset=ref_pos, dst_offset=op)
        op = op + mlen
      } else {
        // Overlapping RLE match
        for k = 0; k < mlen; k = k + 1 {
          out[op + k] = out[ref_pos + k]
        }
        op = op + mlen
      }
    }
    if ip >= in_len {
      break
    }
    ctrl = input[ip].to_int()
    ip = ip + 1
  }
  op
}
