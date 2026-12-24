const levels = new Int32Array(4);
const sampleX = new Int32Array(1752);
const sampleY = new Int32Array(1752);

function __workloadChecksum() {
  levels[0] = -54;
  levels[1] = -18;
  levels[2] = 18;
  levels[3] = 54;
  let digest = 17;
  for (let burst = 0; burst < 47; burst++) {
    const shiftX = (burst * 13) % 31 - 15;
    const shiftY = (burst * 17) % 29 - 14;
    let sumX = 0;
    let sumY = 0;
    for (let i = 0; i < 1752; i++) {
      const label = (57 * i + ((i / 19) | 0) * 37 + 31 * burst) & 15;
      const baseX = i < 32 ? -54 : levels[label & 3];
      const baseY = i < 32 ? 54 : levels[label >> 2];
      const rx = baseX + shiftX + (i * 13 + burst * 17 + ((i / 11) | 0) * 3) % 29 - 14;
      const ry = baseY + shiftY + (i * 7 + burst * 19 + ((i / 31) | 0) * 3) % 27 - 13;
      sampleX[i] = rx;
      sampleY[i] = ry;
      if (i < 32) {
        sumX += rx + 54;
        sumY += ry - 54;
      }
    }
    const corrX = (sumX / 32) | 0;
    const corrY = (sumY / 32) | 0;
    for (let i = 32; i < 1752; i++) {
      const x = sampleX[i] - corrX;
      const y = sampleY[i] - corrY;
      let col = 0;
      let bestDx = x >= -54 ? x + 54 : -54 - x;
      for (let j = 1; j < 4; j++) {
        const d = x >= levels[j] ? x - levels[j] : levels[j] - x;
        if (d < bestDx) {
          bestDx = d;
          col = j;
        }
      }
      let row = 0;
      let bestDy = y >= -54 ? y + 54 : -54 - y;
      for (let j = 1; j < 4; j++) {
        const d = y >= levels[j] ? y - levels[j] : levels[j] - y;
        if (d < bestDy) {
          bestDy = d;
          row = j;
        }
      }
      const dx = x - levels[col];
      const dy = y - levels[row];
      const size = dx * dx + dy * dy;
      digest = (digest * 31 + (4 * row + col) * 7 + size % 101) % 16777213;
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
