package main

texels: [4096]i32
mip_one: [1024]i32
mip_two: [256]i32

// Fold benchmark outputs in the same order as the independent model.
mix :: proc "contextless" (digest: i32, value: i32) -> i32 {
  return (digest * 31 + value) % 16777213
}
// Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
@(export)
benchmark :: proc "contextless" () -> i32 {
  digest: i32 = 17
  mip_case: i32 = 0
  for (mip_case < 28) {
    pos: i32 = 0
    for (pos < 4096) {
      x: i32 = pos % 64
      y: i32 = pos / 64
      texels[pos] = (x * 73 + y * 43 + mip_case * 29 + (x / 9) * (y / 5) * 67) % 256
      pos = pos + 1
    }
    pos = 0
    for (pos < 1024) {
      base: i32 = (pos / 32) * 128 + (pos % 32) * 2
      mip_one[pos] = (texels[base] + texels[base + 1] + texels[base + 64] + texels[base + 65] + 2) / 4
      pos = pos + 1
    }
    pos = 0
    for (pos < 256) {
      base: i32 = (pos / 16) * 64 + (pos % 16) * 2
      mip_two[pos] = (mip_one[base] + mip_one[base + 1] + mip_one[base + 32] + mip_one[base + 33] + 2) / 4
      pos = pos + 1
    }
    sample: i32 = 0
    for (sample < 8192) {
      x_fp: i32 = (sample * (97 + mip_case % 11) + (sample / 37) * 71 + mip_case * 19) % 4096
      y_fp: i32 = (sample * (59 + mip_case % 17) + (sample / 23) * 131 + mip_case * 37) % 4096
      level: i32 = (sample * 13 + mip_case * 7 + (sample / 89) * 31) % 3
      band: i32 = 64
      if (level == 1) {
        band = 32
      } else if (level == 2) {
        band = 16
      }
      scale: i32 = 64 / band
      x_fp = x_fp / scale
      y_fp = y_fp / scale
      x: i32 = x_fp / 64
      y: i32 = y_fp / 64
      xf: i32 = x_fp % 64
      yf: i32 = y_fp % 64
      r: i32 = (x + 1) % band
      b: i32 = (y + 1) % band
      a00: i32 = 0
      a01: i32 = 0
      a10: i32 = 0
      a11: i32 = 0
      if (level == 0) {
        a00 = texels[y * band + x]
        a01 = texels[y * band + r]
        a10 = texels[b * band + x]
        a11 = texels[b * band + r]
      } else if (level == 1) {
        a00 = mip_one[y * band + x]
        a01 = mip_one[y * band + r]
        a10 = mip_one[b * band + x]
        a11 = mip_one[b * band + r]
      } else {
        a00 = mip_two[y * band + x]
        a01 = mip_two[y * band + r]
        a10 = mip_two[b * band + x]
        a11 = mip_two[b * band + r]
      }
      top: i32 = a00 * (64 - xf) + a01 * xf
      bottom: i32 = a10 * (64 - xf) + a11 * xf
      value: i32 = (top * (64 - yf) + bottom * yf + 2048) / 4096
      digest = mix(digest, value)
      sample = sample + 1
    }
    mip_case = mip_case + 1
  }
  return digest
}
