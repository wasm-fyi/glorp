// Standard LZ4 block format encoder, decoder, and exact byte-cost model.

let min_match : Int = 4
let last_literals : Int = 5
let mf_limit : Int = 12
let max_distance : Int = 65535

fn extra_varint_bytes(v : Int) -> Int {
  if v < 15 {
    0
  } else {
    1 + (v - 15) / 255
  }
}

fn literal_step_cost(new_lit_len : Int) -> Int {
  if new_lit_len == 1 {
    2 // token byte + 1st literal byte
  } else if new_lit_len >= 15 && (new_lit_len - 15) % 255 == 0 {
    2 // 1 literal byte + 1 extra varint length byte
  } else {
    1
  }
}

fn match_close_cost(open_lit_len : Int, match_len : Int) -> Int {
  let token_cost = if open_lit_len == 0 { 1 } else { 0 }
  token_cost + 2 + extra_varint_bytes(match_len - min_match)
}

fn write_ext_len(out : FixedArray[Byte], op_start : Int, rem_len : Int) -> Int {
  let mut op = op_start
  let mut v = rem_len
  while v >= 255 {
    out[op] = b'\xFF'
    op = op + 1
    v = v - 255
  }
  out[op] = v.to_byte()
  op + 1
}

pub fn emit_lz4_sequence(
  src : FixedArray[Byte],
  lit_start : Int,
  lit_len : Int,
  offset : Int,
  match_len : Int,
  out : FixedArray[Byte],
  op_start : Int
) -> Int {
  let mut op = op_start
  let lit_code = if lit_len >= 15 { 15 } else { lit_len }
  let ml_code_val = match_len - min_match
  let ml_code = if ml_code_val >= 15 { 15 } else { ml_code_val }
  out[op] = ((lit_code << 4) | ml_code).to_byte()
  op = op + 1

  if lit_len >= 15 {
    op = write_ext_len(out, op, lit_len - 15)
  }
  if lit_len > 0 {
    src.blit_to(out, len=lit_len, src_offset=lit_start, dst_offset=op)
    op = op + lit_len
  }

  out[op] = (offset & 0xFF).to_byte()
  out[op + 1] = ((offset >> 8) & 0xFF).to_byte()
  op = op + 2

  if ml_code_val >= 15 {
    op = write_ext_len(out, op, ml_code_val - 15)
  }
  op
}

pub fn emit_lz4_last_literals(
  src : FixedArray[Byte],
  lit_start : Int,
  lit_len : Int,
  out : FixedArray[Byte],
  op_start : Int
) -> Int {
  let mut op = op_start
  let lit_code = if lit_len >= 15 { 15 } else { lit_len }
  out[op] = (lit_code << 4).to_byte()
  op = op + 1
  if lit_len >= 15 {
    op = write_ext_len(out, op, lit_len - 15)
  }
  if lit_len > 0 {
    src.blit_to(out, len=lit_len, src_offset=lit_start, dst_offset=op)
    op = op + lit_len
  }
  op
}

pub fn lz4_decompress_safe(
  src : FixedArray[Byte],
  src_len : Int,
  dst : FixedArray[Byte],
  dst_cap : Int
) -> Int {
  let mut ip = 0
  let mut op = 0

  while ip < src_len {
    let token = src[ip].to_int()
    ip = ip + 1

    let mut lit_len = token >> 4
    if lit_len == 15 {
      while ip < src_len {
        let ext = src[ip].to_int()
        ip = ip + 1
        lit_len = lit_len + ext
        if ext != 255 {
          break
        }
      }
    }
    if ip + lit_len > src_len || op + lit_len > dst_cap {
      return -1
    }
    if lit_len > 0 {
      src.blit_to(dst, len=lit_len, src_offset=ip, dst_offset=op)
      ip = ip + lit_len
      op = op + lit_len
    }

    if ip >= src_len {
      break
    }
    if ip + 2 > src_len {
      return -2
    }
    let offset = src[ip].to_int() | (src[ip + 1].to_int() << 8)
    ip = ip + 2
    if offset == 0 || offset > op {
      return -3
    }

    let mut match_len = (token & 0x0F) + min_match
    if (token & 0x0F) == 15 {
      while ip < src_len {
        let ext = src[ip].to_int()
        ip = ip + 1
        match_len = match_len + ext
        if ext != 255 {
          break
        }
      }
    }
    if op + match_len > dst_cap {
      return -4
    }

    let ref_pos = op - offset
    if offset >= match_len {
      dst.blit_to(dst, len=match_len, src_offset=ref_pos, dst_offset=op)
      op = op + match_len
    } else {
      for k = 0; k < match_len; k = k + 1 {
        dst[op + k] = dst[ref_pos + k]
      }
      op = op + match_len
    }
  }
  op
}
