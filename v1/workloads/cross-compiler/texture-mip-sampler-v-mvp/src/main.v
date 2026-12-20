module main

__global (
    texels []int
    mip_one []int
    mip_two []int
)

fn mix(digest int, value int) int {
    return (digest * 31 + value) % 16777213
}

// Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
@[export: 'benchmark']
fn benchmark() int {
    if texels.len == 0 {
        texels = []int{len: 4096, init: 0}
    }
    if mip_one.len == 0 {
        mip_one = []int{len: 1024, init: 0}
    }
    if mip_two.len == 0 {
        mip_two = []int{len: 256, init: 0}
    }
  mut digest := 17
  mut mip_case := 0
  for mip_case < 28 {
    mut pos := 0
    for pos < 4096 {
      mut x := pos % 64
      mut y := pos / 64
      texels[pos] = (x * 73 + y * 43 + mip_case * 29 + (x / 9) * (y / 5) * 67) % 256
      pos = pos + 1
    }
    pos = 0
    for pos < 1024 {
      mut base := (pos / 32) * 128 + (pos % 32) * 2
      mip_one[pos] = (texels[base] + texels[base + 1] + texels[base + 64] + texels[base + 65] + 2) / 4
      pos = pos + 1
    }
    pos = 0
    for pos < 256 {
      mut base := (pos / 16) * 64 + (pos % 16) * 2
      mip_two[pos] = (mip_one[base] + mip_one[base + 1] + mip_one[base + 32] + mip_one[base + 33] + 2) / 4
      pos = pos + 1
    }
    mut sample := 0
    for sample < 8192 {
      mut x_fp := (sample * (97 + mip_case % 11) + (sample / 37) * 71 + mip_case * 19) % 4096
      mut y_fp := (sample * (59 + mip_case % 17) + (sample / 23) * 131 + mip_case * 37) % 4096
      mut level := (sample * 13 + mip_case * 7 + (sample / 89) * 31) % 3
      mut band := 64
      if level == 1 {
        band = 32
      } else if level == 2 {
        band = 16
      }
      mut scale := 64 / band
      x_fp = x_fp / scale
      y_fp = y_fp / scale
      mut x := x_fp / 64
      mut y := y_fp / 64
      mut xf := x_fp % 64
      mut yf := y_fp % 64
      mut r := (x + 1) % band
      mut b := (y + 1) % band
      mut a00 := 0
      mut a01 := 0
      mut a10 := 0
      mut a11 := 0
      if level == 0 {
        a00 = texels[y * band + x]
        a01 = texels[y * band + r]
        a10 = texels[b * band + x]
        a11 = texels[b * band + r]
      } else if level == 1 {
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
      mut top := a00 * (64 - xf) + a01 * xf
      mut bottom := a10 * (64 - xf) + a11 * xf
      mut value := (top * (64 - yf) + bottom * yf + 2048) / 4096
      digest = mix(digest, value)
      sample = sample + 1
    }
    mip_case = mip_case + 1
  }
  return digest
}
