fn fnv1a_u32(h : UInt, v : UInt) -> UInt {
  let mut x = h
  x = (x ^ (v & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 8) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 16) & 0xFFU)) * 16777619U
  x = (x ^ ((v >> 24) & 0xFFU)) * 16777619U
  x
}

fn fill_synthetic_texture(tex : FixedArray[Int], width : Int, height : Int) -> Unit {
  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      let dx = x - 32
      let dy = y - 32
      let r2 = dx * dx + dy * dy
      let checker = (((x >> 2) + (y >> 2)) & 1) * 28
      let wave = ((x * 7 + y * 13) ^ ((x * y) >> 2)) & 31
      let r = clamp_u8(x * 3 + 24 + checker + (if r2 < 256 { 48 } else { 0 }))
      let g = clamp_u8(y * 3 + 30 + wave - (r2 >> 5))
      let b = clamp_u8(((x ^ y) * 3) + 40 + (if ((x + y) & 7) < 2 { 36 } else { 0 }))
      let idx = (y * width + x) * 3
      tex[idx] = r
      tex[idx + 1] = g
      tex[idx + 2] = b
    }
  }
}

pub fn benchmark() -> UInt {
  let width = 64
  let height = 64
  let tex : FixedArray[Int] = FixedArray::make(width * height * 3, 0)
  fill_synthetic_texture(tex, width, height)

  let block_in : FixedArray[Int] = FixedArray::make(48, 0)
  let block_dec : FixedArray[Int] = FixedArray::make(48, 0)

  let mut hash = 2166136261U
  let mut total_enc_err = 0
  let mut total_dec_err = 0

  for by = 0; by < height; by = by + 4 {
    for bx = 0; bx < width; bx = bx + 4 {
      // Load 4x4 block in column-major order matching ETC1 pixel index (x * 4 + y)
      for x = 0; x < 4; x = x + 1 {
        for y = 0; y < 4; y = y + 1 {
          let src = ((by + y) * width + (bx + x)) * 3
          let dst = (x * 4 + y) * 3
          block_in[dst] = tex[src]
          block_in[dst + 1] = tex[src + 1]
          block_in[dst + 2] = tex[src + 2]
        }
      }

      let (high, low, enc_err) = pack_etc1_block(block_in)
      decode_etc1_block(high, low, block_dec)

      let mut dec_err = 0
      for i = 0; i < 48; i = i + 1 {
        let d = block_dec[i] - block_in[i]
        dec_err = dec_err + d * d
      }
      total_enc_err = total_enc_err + enc_err
      total_dec_err = total_dec_err + dec_err

      hash = fnv1a_u32(hash, high)
      hash = fnv1a_u32(hash, low)
      hash = fnv1a_u32(hash, dec_err.reinterpret_as_uint())
    }
  }

  // Verify encoder predicted squared error matches actual decoder reconstruction error
  let diff_err = if total_enc_err == total_dec_err { 0U } else { 0xDEAD0001U }
  hash = fnv1a_u32(hash, total_dec_err.reinterpret_as_uint() ^ diff_err)
  hash
}
