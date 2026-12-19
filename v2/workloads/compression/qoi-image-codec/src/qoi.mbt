pub struct QoiHeader {
  width : Int
  height : Int
  channels : Int
  colorspace : Int
}

fn qoi_hash(r : Int, g : Int, b : Int, a : Int) -> Int {
  (r * 3 + g * 5 + b * 7 + a * 11) & 63
}

fn pack_rgba(r : Int, g : Int, b : Int, a : Int) -> UInt {
  ((r & 0xFF).reinterpret_as_uint() << 24) |
  ((g & 0xFF).reinterpret_as_uint() << 16) |
  ((b & 0xFF).reinterpret_as_uint() << 8) |
  (a & 0xFF).reinterpret_as_uint()
}

fn unpack_rgba(px : UInt) -> (Int, Int, Int, Int) {
  let r = ((px >> 24) & 0xFFU).reinterpret_as_int()
  let g = ((px >> 16) & 0xFFU).reinterpret_as_int()
  let b = ((px >> 8) & 0xFFU).reinterpret_as_int()
  let a = (px & 0xFFU).reinterpret_as_int()
  (r, g, b, a)
}

fn wrap_i8(v : Int) -> Int {
  let x = v & 0xFF
  if x >= 128 { x - 256 } else { x }
}

pub fn qoi_encode(
  pixels : FixedArray[Byte],
  width : Int,
  height : Int,
  channels : Int,
  colorspace : Int,
) -> (FixedArray[Byte], Int, UInt64) {
  let num_pixels = width * height
  let max_size = num_pixels * (channels + 1) + 22
  let out = FixedArray::make(max_size, b'\x00')
  // Header: "qoif" + big-endian width, height, channels, colorspace
  out[0] = b'q'
  out[1] = b'o'
  out[2] = b'i'
  out[3] = b'f'
  out[4] = ((width >> 24) & 0xFF).to_byte()
  out[5] = ((width >> 16) & 0xFF).to_byte()
  out[6] = ((width >> 8) & 0xFF).to_byte()
  out[7] = (width & 0xFF).to_byte()
  out[8] = ((height >> 24) & 0xFF).to_byte()
  out[9] = ((height >> 16) & 0xFF).to_byte()
  out[10] = ((height >> 8) & 0xFF).to_byte()
  out[11] = (height & 0xFF).to_byte()
  out[12] = channels.to_byte()
  out[13] = colorspace.to_byte()

  let index = FixedArray::make(64, 0U)
  let mut p = 14
  let mut pr = 0
  let mut pg = 0
  let mut pb = 0
  let mut pa = 255
  let mut run = 0
  let mut op_stats : UInt64 = 0UL

  for i = 0; i < num_pixels; i = i + 1 {
    let off = i * channels
    let r = pixels[off].to_int()
    let g = pixels[off + 1].to_int()
    let b = pixels[off + 2].to_int()
    let a = if channels == 4 { pixels[off + 3].to_int() } else { 255 }

    if r == pr && g == pg && b == pb && a == pa {
      run = run + 1
      if run == 62 || i == num_pixels - 1 {
        out[p] = (0xC0 | (run - 1)).to_byte()
        p = p + 1
        run = 0
        op_stats = op_stats + 1UL
      }
    } else {
      if run > 0 {
        out[p] = (0xC0 | (run - 1)).to_byte()
        p = p + 1
        run = 0
        op_stats = op_stats + 1UL
      }

      let px_u = pack_rgba(r, g, b, a)
      let idx = qoi_hash(r, g, b, a)
      if index[idx] == px_u {
        out[p] = idx.to_byte()
        p = p + 1
        op_stats = op_stats + 3UL
      } else {
        index[idx] = px_u
        if a == pa {
          let vr = wrap_i8(r - pr)
          let vg = wrap_i8(g - pg)
          let vb = wrap_i8(b - pb)
          let vg_r = wrap_i8(vr - vg)
          let vg_b = wrap_i8(vb - vg)

          if vr >= -2 && vr <= 1 && vg >= -2 && vg <= 1 && vb >= -2 && vb <= 1 {
            out[p] = (0x40 | ((vr + 2) << 4) | ((vg + 2) << 2) | (vb + 2)).to_byte()
            p = p + 1
            op_stats = op_stats + 7UL
          } else if vg_r >= -8 && vg_r <= 7 && vg >= -32 && vg <= 31 && vg_b >= -8 && vg_b <= 7 {
            out[p] = (0x80 | (vg + 32)).to_byte()
            out[p + 1] = (((vg_r + 8) << 4) | (vg_b + 8)).to_byte()
            p = p + 2
            op_stats = op_stats + 13UL
          } else {
            out[p] = b'\xFE'
            out[p + 1] = r.to_byte()
            out[p + 2] = g.to_byte()
            out[p + 3] = b.to_byte()
            p = p + 4
            op_stats = op_stats + 19UL
          }
        } else {
          out[p] = b'\xFF'
          out[p + 1] = r.to_byte()
          out[p + 2] = g.to_byte()
          out[p + 3] = b.to_byte()
          out[p + 4] = a.to_byte()
          p = p + 5
          op_stats = op_stats + 23UL
        }
      }
      pr = r
      pg = g
      pb = b
      pa = a
    }
  }

  // 8-byte end marker: 7 zero bytes followed by 0x01
  out.fill(b'\x00', start=p, end=p + 7)
  out[p + 7] = b'\x01'
  let total_len = p + 8
  let trimmed = FixedArray::make(total_len, b'\x00')
  FixedArray::unsafe_blit(trimmed, 0, out, 0, total_len)
  (trimmed, total_len, op_stats)
}

pub fn qoi_decode(data : FixedArray[Byte], len : Int) -> (QoiHeader, FixedArray[Byte], Bool) {
  if len < 22 ||
    data[0] != b'q' ||
    data[1] != b'o' ||
    data[2] != b'i' ||
    data[3] != b'f' {
    return ({ width: 0, height: 0, channels: 0, colorspace: 0 }, FixedArray::make(0, b'\x00'), false)
  }

  let width = (data[4].to_int() << 24) |
    (data[5].to_int() << 16) |
    (data[6].to_int() << 8) |
    data[7].to_int()
  let height = (data[8].to_int() << 24) |
    (data[9].to_int() << 16) |
    (data[10].to_int() << 8) |
    data[11].to_int()
  let channels = data[12].to_int()
  let colorspace = data[13].to_int()
  let hdr : QoiHeader = { width, height, channels, colorspace }

  if width <= 0 || height <= 0 || (channels != 3 && channels != 4) {
    return (hdr, FixedArray::make(0, b'\x00'), false)
  }

  let num_pixels = width * height
  let out = FixedArray::make(num_pixels * channels, b'\x00')
  let index = FixedArray::make(64, 0U)

  let mut r = 0
  let mut g = 0
  let mut b = 0
  let mut a = 255
  let mut run = 0
  let mut p = 14
  let chunks_end = len - 8

  for i = 0; i < num_pixels; i = i + 1 {
    if run > 0 {
      run = run - 1
    } else if p < chunks_end {
      let b1 = data[p].to_int()
      p = p + 1
      if b1 == 0xFE {
        r = data[p].to_int()
        g = data[p + 1].to_int()
        b = data[p + 2].to_int()
        p = p + 3
      } else if b1 == 0xFF {
        r = data[p].to_int()
        g = data[p + 1].to_int()
        b = data[p + 2].to_int()
        a = data[p + 3].to_int()
        p = p + 4
      } else {
        let tag = b1 & 0xC0
        if tag == 0x00 {
          let (nr, ng, nb, na) = unpack_rgba(index[b1])
          r = nr
          g = ng
          b = nb
          a = na
        } else if tag == 0x40 {
          r = (r + ((b1 >> 4) & 0x03) - 2) & 0xFF
          g = (g + ((b1 >> 2) & 0x03) - 2) & 0xFF
          b = (b + (b1 & 0x03) - 2) & 0xFF
        } else if tag == 0x80 {
          let b2 = data[p].to_int()
          p = p + 1
          let vg = (b1 & 0x3F) - 32
          r = (r + vg - 8 + ((b2 >> 4) & 0x0F)) & 0xFF
          g = (g + vg) & 0xFF
          b = (b + vg - 8 + (b2 & 0x0F)) & 0xFF
        } else {
          run = b1 & 0x3F
        }
      }
      index[qoi_hash(r, g, b, a)] = pack_rgba(r, g, b, a)
    }

    let off = i * channels
    out[off] = r.to_byte()
    out[off + 1] = g.to_byte()
    out[off + 2] = b.to_byte()
    if channels == 4 {
      out[off + 3] = a.to_byte()
    }
  }

  (hdr, out, true)
}
