const palette = new Int32Array(64);

function __workloadChecksum() {
  let digest = 17;
  for (let scene = 0; scene < 47; scene++) {
    const width = 29 + (17 * scene) % 91;
    const height = 37 + (11 * scene) % 49;
    for (let entry = 0; entry < 64; entry++) {
      const r = (entry * 19 + scene * 7) & 255;
      const g = (entry * 13 + scene * 11) & 255;
      const b = (entry * 23 + scene * 17) & 255;
      palette[entry] = (77 * r + 150 * g + 29 * b + 128) >> 8;
    }
    for (let line = 0; line < height; line++) {
      const l5 = 19 * ((line / 5) | 0) + 5 * scene;
      const l2 = 2 * line;
      for (let col = 0; col < width; col++) {
        const index = (13 * ((col / 7) | 0) + l5 + col * line) & 63;
        digest = (digest * 31 + palette[index] + (col + l2) % 37) % 16777213;
      }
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
