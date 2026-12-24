function __workloadChecksum() {
  let digest = 17;
  for (let calibration = 0; calibration < 28; calibration++) {
    const cal7 = calibration * 7;
    const cal17 = calibration * 17;
    for (let sample = 0; sample < 3900; sample++) {
      const effort = (sample * 137 + ((sample / 21) | 0) * 17) % 640;
      const temp = (sample * 23 + cal17 + ((sample / 17) | 0) * 3) % 448;
      const x = effort >> 6;
      const dx = effort & 63;
      const y = temp >> 6;
      const dy = temp & 63;
      const wx0 = 64 - dx;
      const wx1 = dx;
      const wy0 = 64 - dy;
      const wy1 = dy;
      const x0sq9 = x * x * 9;
      const x1sq9 = (x + 1) * (x + 1) * 9;
      const y0_17 = y * 17;
      const y1_17 = (y + 1) * 17;
      const v00 = (y0_17 + x0sq9 + cal7) % 255 - 91;
      const v01 = (y1_17 + x0sq9 + cal7) % 255 - 91;
      const v10 = (y0_17 + x1sq9 + cal7) % 255 - 91;
      const v11 = (y1_17 + x1sq9 + cal7) % 255 - 91;
      const num = wx0 * wy0 * v00 + wx0 * wy1 * v01 + wx1 * wy0 * v10 + wx1 * wy1 * v11;
      const offset = (num / 4096) | 0;
      digest = (digest * 31 + ((effort * 21) >> 6) + offset + 158) % 16777213;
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
