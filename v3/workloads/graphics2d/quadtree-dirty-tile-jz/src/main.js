const ptX = new Int32Array(42);
const ptY = new Int32Array(42);
const seen = new Int32Array(1024);

function __workloadChecksum() {
  let digest = 17;
  seen.fill(0);
  let stamp = 0;
  for (let scene = 0; scene < 29; scene++) {
    for (let frame = 1; frame < 87; frame++) {
      for (let change = 0; change < 42; change++) {
        ptX[change] = (change * 71 + frame * 17 + scene * 31) & 63;
        ptY[change] = (change * 11 + frame * 41 + scene * 23) & 63;
      }
      let dirty = 0;
      let base = 0;
      for (let level = 1; level < 7; level++) {
        stamp++;
        const dimension = 64 >> level;
        for (let change = 0; change < 42; change++) {
          const x = ptX[change] >> level;
          const y = ptY[change] >> level;
          const idx = y * dimension + x;
          if (seen[idx] !== stamp) {
            seen[idx] = stamp;
            dirty += 1 + ((base + idx) % 31);
          }
        }
        base += dimension * dimension;
      }
      digest = (digest * 31 + 13 * dirty + frame) % 16777213;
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
