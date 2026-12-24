function quot(a, b) { return Math.trunc(a / b) }

// Fold benchmark outputs in the same order as the independent model.
function mix(digest, value) {
  return (digest * 31 + value) % 16777213
}

// Builds two image mip levels and evaluates subpixel bilinear samples along deterministic camera paths.
const texels = new Int32Array(new ArrayBuffer(4 * 4096), 0, 4096)
const mip_one = new Int32Array(new ArrayBuffer(4 * 1024), 0, 1024)
const mip_two = new Int32Array(new ArrayBuffer(4 * 256), 0, 256)

function __workloadChecksum() {
  let digest = 17
  let mip_case = 0
  while (mip_case < 28) {
    let pos = 0
    while (pos < 4096) {
      let x = pos % 64
      let y = quot(pos, 64)
      texels[pos] = (x * 73 + y * 43 + mip_case * 29 + quot(x, 9) * quot(y, 5) * 67) % 256
      pos = pos + 1
    }
    pos = 0
    while (pos < 1024) {
      let base = quot(pos, 32) * 128 + pos % 32 * 2
      mip_one[pos] = quot(texels[base] + texels[base + 1] + texels[base + 64] + texels[base + 65] + 2, 4)
      pos = pos + 1
    }
    pos = 0
    while (pos < 256) {
      let base = quot(pos, 16) * 64 + pos % 16 * 2
      mip_two[pos] = quot(mip_one[base] + mip_one[base + 1] + mip_one[base + 32] + mip_one[base + 33] + 2, 4)
      pos = pos + 1
    }
    let sample = 0
    while (sample < 8192) {
      let x_fp = (sample * (97 + mip_case % 11) + quot(sample, 37) * 71 + mip_case * 19) % 4096
      let y_fp = (sample * (59 + mip_case % 17) + quot(sample, 23) * 131 + mip_case * 37) % 4096
      let level = (sample * 13 + mip_case * 7 + quot(sample, 89) * 31) % 3
      let band = 64
      if (level == 1) {
        band = 32
      } else if (level == 2) {
        band = 16
      }
      let scale = quot(64, band)
      x_fp = quot(x_fp, scale)
      y_fp = quot(y_fp, scale)
      let x = quot(x_fp, 64)
      let y = quot(y_fp, 64)
      let xf = x_fp % 64
      let yf = y_fp % 64
      let r = (x + 1) % band
      let b = (y + 1) % band
      let a00 = 0
      let a01 = 0
      let a10 = 0
      let a11 = 0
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
      let value = quot(top * (64 - yf) + bottom * yf + 2048, 4096)
      digest = mix(digest, value)
      sample = sample + 1
    }
    mip_case = mip_case + 1
  }
  return digest
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
