// Fold benchmark outputs in the same order as the independent model.
///|
fn mix(digest: Int, value: Int) -> Int {
  return (digest * 31 + value) % 16777213
}

// Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
///|
pub fn benchmark() -> Int {
  let texels : FixedArray[Int] = FixedArray::make(4096, 0)
  let mip_one : FixedArray[Int] = FixedArray::make(1024, 0)
  let mip_two : FixedArray[Int] = FixedArray::make(256, 0)
  let mut digest = 17
  let mut mip_case = 0
  while (mip_case < 28) {
    let mut pos = 0
    while (pos < 4096) {
      let x = pos % 64
      let y = pos / 64
      texels[pos] = (x * 73 + y * 43 + mip_case * 29 + (x / 9) * (y / 5) * 67) % 256
      pos = pos + 1
    }
    pos = 0
    while (pos < 1024) {
      let base = (pos / 32) * 128 + (pos % 32) * 2
      mip_one[pos] = (texels[base] + texels[base + 1] + texels[base + 64] + texels[base + 65] + 2) / 4
      pos = pos + 1
    }
    pos = 0
    while (pos < 256) {
      let base = (pos / 16) * 64 + (pos % 16) * 2
      mip_two[pos] = (mip_one[base] + mip_one[base + 1] + mip_one[base + 32] + mip_one[base + 33] + 2) / 4
      pos = pos + 1
    }
    let mut sample = 0
    while (sample < 8192) {
      let mut x_fp = (sample * (97 + mip_case % 11) + (sample / 37) * 71 + mip_case * 19) % 4096
      let mut y_fp = (sample * (59 + mip_case % 17) + (sample / 23) * 131 + mip_case * 37) % 4096
      let level = (sample * 13 + mip_case * 7 + (sample / 89) * 31) % 3
      let mut band = 64
      if (level == 1) {
        band = 32
      } else if (level == 2) {
        band = 16
      }
      let scale = 64 / band
      x_fp = x_fp / scale
      y_fp = y_fp / scale
      let x = x_fp / 64
      let y = y_fp / 64
      let xf = x_fp % 64
      let yf = y_fp % 64
      let r = (x + 1) % band
      let b = (y + 1) % band
      let mut a00 = 0
      let mut a01 = 0
      let mut a10 = 0
      let mut a11 = 0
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
      let top = a00 * (64 - xf) + a01 * xf
      let bottom = a10 * (64 - xf) + a11 * xf
      let value = (top * (64 - yf) + bottom * yf + 2048) / 4096
      digest = mix(digest, value)
      sample = sample + 1
    }
    mip_case = mip_case + 1
  }
  return digest
}
