// Separable 5-tap Gaussian blur + 3x3 Sobel gradient + non-maximum suppression on 96x96 image.
const W = 96;
const H = 96;
const SZ = W * H;

const img = new Int32Array(SZ);
const tmp = new Int32Array(SZ);
const blur = new Int32Array(SZ);
const gradMag = new Int32Array(SZ);
const gradDir = new Uint8Array(SZ);
const edges = new Uint8Array(SZ);

function generateImage() {
  for (let y = 0; y < H; y++) {
    for (let x = 0; x < W; x++) {
      const dx = x - 48;
      const dy = y - 48;
      const r2 = dx * dx + dy * dy;
      let val = 24 + ((x + y) >> 1);
      if (r2 < 900) val += 110;
      if (r2 < 225) val -= 70;
      if (((x >> 3) ^ (y >> 3)) & 1) val += 36;
      if (x > 16 && x < 42 && y > 18 && y < 44) val = 220;
      if (val > 255) val = 255;
      img[y * W + x] = val;
    }
  }
}

function __workloadChecksum() {
  generateImage();

  // Horizontal 5-tap Gaussian [1, 4, 6, 4, 1] / 16
  for (let y = 0; y < H; y++) {
    const row = y * W;
    for (let x = 0; x < W; x++) {
      const xm2 = x >= 2 ? x - 2 : 0;
      const xm1 = x >= 1 ? x - 1 : 0;
      const xp1 = x + 1 < W ? x + 1 : W - 1;
      const xp2 = x + 2 < W ? x + 2 : W - 1;
      tmp[row + x] = (img[row + xm2] + (img[row + xm1] << 2) + img[row + x] * 6 + (img[row + xp1] << 2) + img[row + xp2] + 8) >> 4;
    }
  }

  // Vertical 5-tap Gaussian
  for (let y = 0; y < H; y++) {
    const ym2 = (y >= 2 ? y - 2 : 0) * W;
    const ym1 = (y >= 1 ? y - 1 : 0) * W;
    const y0 = y * W;
    const yp1 = (y + 1 < H ? y + 1 : H - 1) * W;
    const yp2 = (y + 2 < H ? y + 2 : H - 1) * W;
    for (let x = 0; x < W; x++) {
      blur[y0 + x] = (tmp[ym2 + x] + (tmp[ym1 + x] << 2) + tmp[y0 + x] * 6 + (tmp[yp1 + x] << 2) + tmp[yp2 + x] + 8) >> 4;
    }
  }

  // 3x3 Sobel gradient magnitude and quantized 4-way orientation
  for (let i = 0; i < SZ; i++) {
    gradMag[i] = 0;
    gradDir[i] = 0;
    edges[i] = 0;
  }

  for (let y = 1; y < H - 1; y++) {
    const rm1 = (y - 1) * W;
    const r0 = y * W;
    const rp1 = (y + 1) * W;
    for (let x = 1; x < W - 1; x++) {
      const gx = -blur[rm1 + x - 1] + blur[rm1 + x + 1]
                 - (blur[r0 + x - 1] << 1) + (blur[r0 + x + 1] << 1)
                 - blur[rp1 + x - 1] + blur[rp1 + x + 1];
      const gy = -blur[rm1 + x - 1] - (blur[rm1 + x] << 1) - blur[rm1 + x + 1]
                 + blur[rp1 + x - 1] + (blur[rp1 + x] << 1) + blur[rp1 + x + 1];
      const ax = gx < 0 ? -gx : gx;
      const ay = gy < 0 ? -gy : gy;
      gradMag[r0 + x] = ax + ay;

      // Quantize angle into 0 (horiz), 1 (diag45), 2 (vert), 3 (diag135)
      if (ax > (ay << 1)) {
        gradDir[r0 + x] = 0;
      } else if (ay > (ax << 1)) {
        gradDir[r0 + x] = 2;
      } else if ((gx ^ gy) >= 0) {
        gradDir[r0 + x] = 1;
      } else {
        gradDir[r0 + x] = 3;
      }
    }
  }

  // Non-maximum suppression + double thresholding
  let edgeCount = 0;
  for (let y = 1; y < H - 1; y++) {
    const r0 = y * W;
    for (let x = 1; x < W - 1; x++) {
      const idx = r0 + x;
      const m = gradMag[idx];
      if (m < 40) continue;
      const d = gradDir[idx];
      let n1 = 0;
      let n2 = 0;
      if (d === 0) {
        n1 = gradMag[idx - 1];
        n2 = gradMag[idx + 1];
      } else if (d === 2) {
        n1 = gradMag[idx - W];
        n2 = gradMag[idx + W];
      } else if (d === 1) {
        n1 = gradMag[idx - W - 1];
        n2 = gradMag[idx + W + 1];
      } else {
        n1 = gradMag[idx - W + 1];
        n2 = gradMag[idx + W - 1];
      }
      if (m >= n1 && m >= n2) {
        edges[idx] = m >= 120 ? 2 : 1;
        edgeCount++;
      }
    }
  }

  let hash = 2166136261 >>> 0;
  for (let i = 0; i < SZ; i++) {
    hash = Math.imul(hash ^ ((edges[i] << 6) ^ (gradMag[i] & 63)), 16777619) >>> 0;
  }
  hash = Math.imul(hash ^ edgeCount, 16777619) >>> 0;
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
