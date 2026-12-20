fn fnv1a_u64(h : UInt64, v : UInt64) -> UInt64 {
  let mut x = h
  let mut w = v
  for _i = 0; _i < 8; _i = _i + 1 {
    x = (x ^ (w & 0xFFUL)) * 1099511628211UL
    w = w >> 8
  }
  x
}

fn xorshift32(s : UInt) -> UInt {
  let mut x = s
  x = x ^ (x << 13)
  x = x ^ (x >> 17)
  x = x ^ (x << 5)
  x
}

fn synthesize_bayer_scene(width : Int, height : Int, bit_depth : Int) -> RawMosaic {
  let max_val = (1 << bit_depth) - 1
  let n = width * height
  let data = FixedArray::make(n, 0)
  let mut rng = 0x13579BDFU + bit_depth.reinterpret_as_uint()
  let cx = width / 2
  let cy = height / 2

  for y = 0; y < height; y = y + 1 {
    for x = 0; x < width; x = x + 1 {
      rng = xorshift32(rng)
      let mut r = 0
      let mut g = 0
      let mut b = 0

      // Top-left quadrant: flat color chart patches (verifies DC exactness)
      if x < cx && y < cy {
        let px = x / 16
        let py = y / 16
        let pid = (py * 5 + px) % 6
        if pid == 0 {
          r = max_val * 3 / 4
          g = max_val / 4
          b = max_val / 5
        } else if pid == 1 {
          r = max_val / 6
          g = max_val * 4 / 5
          b = max_val / 3
        } else if pid == 2 {
          r = max_val / 5
          g = max_val / 3
          b = max_val * 5 / 6
        } else if pid == 3 {
          r = max_val * 7 / 8
          g = max_val * 7 / 8
          b = max_val / 8
        } else if pid == 4 {
          r = max_val / 2
          g = max_val / 2
          b = max_val / 2
        } else {
          r = max_val * 4 / 5
          g = max_val / 5
          b = max_val * 3 / 5
        }
      } else if x >= cx && y < cy {
        // Top-right quadrant: diagonal high-frequency edges + starburst lines
        let dx = x - cx
        let diag = (dx * 3 - y * 2) & 15
        let edge = if diag < 8 { max_val * 4 / 5 } else { max_val / 7 }
        r = edge
        g = (edge * 3 + max_val / 4) / 4
        b = max_val - edge / 2
      } else {
        // Bottom half: smooth radial zone-plate + subtle Bayer sensor shot noise
        let dx = x - cx
        let dy = y - cy
        let r2 = dx * dx + dy * dy
        let wave = (r2 * 13 + x * 7 + y * 11) & 255
        let base_r = (wave * max_val) >> 8
        let base_g = (((wave + 85) & 255) * max_val) >> 8
        let base_b = (((wave + 170) & 255) * max_val) >> 8
        let noise = (rng & 7U).reinterpret_as_int() - 3
        r = if base_r + noise < 0 { 0 } else if base_r + noise > max_val { max_val } else { base_r + noise }
        g = if base_g + noise < 0 { 0 } else if base_g + noise > max_val { max_val } else { base_g + noise }
        b = if base_b + noise < 0 { 0 } else if base_b + noise > max_val { max_val } else { base_b + noise }
      }

      // Sample according to RGGB CFA
      let even_y = (y & 1) == 0
      let even_x = (x & 1) == 0
      let val = if even_y && even_x {
        r
      } else if !even_y && !even_x {
        b
      } else {
        g
      }
      data[y * width + x] = val
    }
  }

  { width, height, bit_depth, max_val, data }
}

fn verify_flat_patch(img : RgbImage, max_val : Int) -> Bool {
  // Check interior of top-left patch (0..15, 0..15) at (6..10, 6..10)
  let exp_r = max_val * 3 / 4
  let exp_g = max_val / 4
  let exp_b = max_val / 5
  for y = 6; y < 10; y = y + 1 {
    for x = 6; x < 10; x = x + 1 {
      let idx = y * img.width + x
      if (img.r[idx] - exp_r).abs() > 1 ||
         (img.g[idx] - exp_g).abs() > 1 ||
         (img.b[idx] - exp_b).abs() > 1 {
        return false
      }
    }
  }
  true
}

pub fn benchmark() -> UInt64 {
  let mut hash = 14695981039346656037UL

  // 12-bit RAW 160x120 sensor frame
  let raw12 = synthesize_bayer_scene(160, 120, 12)
  let rgb12 = malvar_he_cutler_demosaic(raw12)
  if !verify_flat_patch(rgb12, raw12.max_val) {
    return 0xBAD0120000000001UL
  }

  let n12 = rgb12.width * rgb12.height
  let mut sum_r : UInt64 = 0UL
  let mut sum_g : UInt64 = 0UL
  let mut sum_b : UInt64 = 0UL
  for i = 0; i < n12; i = i + 1 {
    let r = rgb12.r[i]
    let g = rgb12.g[i]
    let b = rgb12.b[i]
    sum_r = sum_r + r.to_uint64()
    sum_g = sum_g + g.to_uint64()
    sum_b = sum_b + b.to_uint64()
    let packed = (r.to_uint64() << 32) | (g.to_uint64() << 16) | b.to_uint64()
    hash = fnv1a_u64(hash, packed)
  }
  hash = fnv1a_u64(hash, sum_r ^ (sum_g << 1) ^ (sum_b << 2))

  // 16-bit RAW 96x64 sensor frame
  let raw16 = synthesize_bayer_scene(96, 64, 16)
  let rgb16 = malvar_he_cutler_demosaic(raw16)
  if !verify_flat_patch(rgb16, raw16.max_val) {
    return 0xBAD0160000000002UL
  }

  let n16 = rgb16.width * rgb16.height
  for i = 0; i < n16; i = i + 1 {
    let packed = (rgb16.r[i].to_uint64() << 32) |
      (rgb16.g[i].to_uint64() << 16) |
      rgb16.b[i].to_uint64()
    hash = fnv1a_u64(hash, packed)
  }

  hash
}
