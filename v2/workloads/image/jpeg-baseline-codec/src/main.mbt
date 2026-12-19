fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  (h ^ v) * 1099511628211UL
}

fn synthesize_test_rgb(width : Int, height : Int, variant : Int) -> FixedArray[Int] {
  let rgb = FixedArray::make(width * height * 3, 0)
  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      let idx = (y * width + x) * 3
      // Smooth gradients + radial rings + diagonal stripes + high-freq edges
      let dx = x - width / 2
      let dy = y - height / 2
      let r2 = dx * dx + dy * dy
      let ring = ((r2 >> 4) + variant * 19) & 0x3F
      let base_r = clamp_u8((x * 255) / width + ring - 20)
      let base_g = clamp_u8((y * 255) / height + ((x ^ y) & 0x1F) + variant * 11)
      let base_b = clamp_u8(200 - (r2 >> 5) + (((x + y) & 8) * 3))
      rgb[idx + 0] = base_r
      rgb[idx + 1] = base_g
      rgb[idx + 2] = base_b
    }
  }
  rgb
}

pub fn benchmark() -> UInt64 {
  let width = 96
  let height = 96
  let mut hash = 14695981039346656037UL

  let qualities : FixedArray[Int] = [75, 50]
  for round = 0; round < 2; round = round + 1 {
    let src = synthesize_test_rgb(width, height, round)
    let jpeg_bytes = encode_jpeg_baseline(src, width, height, qualities[round])
    let dec = decode_jpeg_baseline(jpeg_bytes)

    hash = fnv1a_u64(hash, jpeg_bytes.length().to_uint64())
    for i = 0; i < jpeg_bytes.length(); i = i + 1 {
      hash = fnv1a_u64(hash, jpeg_bytes[i].to_int().to_uint64())
    }

    let mut sad = 0L
    for i = 0; i < dec.rgb.length(); i = i + 1 {
      let d = src[i] - dec.rgb[i]
      sad = sad + (if d < 0 { -d } else { d }).to_int64()
      hash = fnv1a_u64(hash, dec.rgb[i].to_uint64())
    }
    hash = fnv1a_u64(hash, sad.reinterpret_as_uint64())
  }

  hash
}
