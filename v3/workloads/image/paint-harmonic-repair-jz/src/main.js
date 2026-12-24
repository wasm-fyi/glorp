const image = new Int32Array(32 * 40);
const defectIdx = new Int32Array(32 * 40);
const nextVal = new Int32Array(32 * 40);

function __workloadChecksum() {
  let digest = 17;
  for (let plate = 0; plate < 27; plate++) {
    const cx = 10 + ((plate * 3) % 22);
    const cy = 6 + ((plate * 5) % 20);
    let defectCount = 0;
    for (let y = 0; y < 32; y++) {
      const rowBase = y * 40;
      const dy = y - cy;
      const dy2 = dy * dy;
      for (let x = 0; x < 40; x++) {
        const idx = rowBase + x;
        const dx = x - cx;
        let val = (7 * x + 13 * y + x * y + 11 * plate) & 255;
        if (x > 0 && x < 39 && y > 0 && y < 31 && 2 * dx * dx + dy2 < 40) {
          defectIdx[defectCount] = idx;
          defectCount++;
          val = 128;
        }
        image[idx] = val;
      }
    }
    for (let iter = 0; iter < 28; iter++) {
      for (let k = 0; k < defectCount; k++) {
        const idx = defectIdx[k] | 0;
        nextVal[k] = (image[idx - 1] + image[idx + 1] + image[idx - 40] + image[idx + 40] + 2) >> 2;
      }
      for (let k = 0; k < defectCount; k++) {
        const idx = defectIdx[k] | 0;
        image[idx] = nextVal[k];
      }
    }
    for (let k = 0; k < defectCount; k++) {
      const idx = defectIdx[k] | 0;
      digest = (digest * 31 + 3 * idx + image[idx]) % 16777213;
    }
  }
  return digest >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
