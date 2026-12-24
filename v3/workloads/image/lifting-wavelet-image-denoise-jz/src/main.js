const field = new Int32Array(48 * 64);
const bitmap = new Int32Array(48 * 64);
const tmpIn = new Int32Array(64);
const tmpOut = new Int32Array(64);
const tmpHalf = new Int32Array(32);

function analysis(n) {
  const half = n >> 1;
  for (let i = 0; i < half; i++) {
    const left = tmpIn[i << 1];
    const right = i + 1 < half ? tmpIn[(i + 1) << 1] : tmpIn[(half - 1) << 1];
    tmpHalf[i] = tmpIn[(i << 1) + 1] - ((left + right) >> 1);
  }
  for (let i = 0; i < half; i++) {
    const a = tmpHalf[i];
    const b = i > 0 ? tmpHalf[i - 1] : tmpHalf[0];
    tmpOut[i] = tmpIn[i << 1] + ((a + b + 2) >> 2);
    tmpOut[half + i] = a;
  }
}

function synthesize(n) {
  const half = n >> 1;
  for (let i = 0; i < half; i++) {
    const a = tmpIn[half + i];
    const b = i > 0 ? tmpIn[half + i - 1] : tmpIn[half];
    tmpHalf[i] = tmpIn[i] - ((a + b + 2) >> 2);
  }
  for (let i = 0; i < half; i++) {
    const a = tmpHalf[i];
    const b = i + 1 < half ? tmpHalf[i + 1] : tmpHalf[half - 1];
    tmpOut[i << 1] = a;
    tmpOut[(i << 1) + 1] = tmpIn[half + i] + ((a + b) >> 1);
  }
}

function __workloadChecksum() {
  let checksum = 17;
  for (let image = 0; image < 37; image++) {
    for (let y = 0; y < 48; y++) {
      const yDiv6 = (y / 6) | 0;
      const rowBase = y * 64;
      for (let x = 0; x < 64; x++) {
        const val =
          ((13 * yDiv6 + 11 * ((x / 13) | 0) + (((x * y) / 19) | 0) + 17 * image) % 211) +
          ((31 * y + 53 * x + 97 * image) % 33) -
          16;
        field[rowBase + x] = val;
        bitmap[rowBase + x] = val;
      }
    }

    for (let pass = 0; pass < 2; pass++) {
      const height = pass === 0 ? 48 : 24;
      const width = pass === 0 ? 64 : 32;
      for (let y = 0; y < height; y++) {
        const rowBase = y * 64;
        for (let x = 0; x < width; x++) tmpIn[x] = bitmap[rowBase + x];
        analysis(width);
        for (let x = 0; x < width; x++) bitmap[rowBase + x] = tmpOut[x];
      }
      for (let x = 0; x < width; x++) {
        for (let y = 0; y < height; y++) tmpIn[y] = bitmap[y * 64 + x];
        analysis(height);
        for (let y = 0; y < height; y++) bitmap[y * 64 + x] = tmpOut[y];
      }
    }

    const threshold = 5 + (image % 11);
    for (let y = 0; y < 48; y++) {
      const rowBase = y * 64;
      for (let x = 0; x < 64; x++) {
        if (x >= 16 || y >= 12) {
          const coef = bitmap[rowBase + x];
          const absC = coef < 0 ? -coef : coef;
          const mag = absC > threshold ? absC - threshold : 0;
          bitmap[rowBase + x] = coef < 0 ? -mag : mag;
        }
      }
    }

    for (let pass = 0; pass < 2; pass++) {
      const height = pass === 0 ? 24 : 48;
      const width = pass === 0 ? 32 : 64;
      for (let x = 0; x < width; x++) {
        for (let y = 0; y < height; y++) tmpIn[y] = bitmap[y * 64 + x];
        synthesize(height);
        for (let y = 0; y < height; y++) bitmap[y * 64 + x] = tmpOut[y];
      }
      for (let y = 0; y < height; y++) {
        const rowBase = y * 64;
        for (let x = 0; x < width; x++) tmpIn[x] = bitmap[rowBase + x];
        synthesize(width);
        for (let x = 0; x < width; x++) bitmap[rowBase + x] = tmpOut[x];
      }
    }

    for (let i = 0; i < 48 * 64; i++) {
      const source = field[i];
      const target = bitmap[i];
      let diff = target - source;
      if (diff < 0) diff = -diff;
      checksum = (31 * checksum + 256 + target + 7 * diff) % 16777213;
      if (checksum < 0) checksum += 16777213;
    }
  }
  return checksum >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
