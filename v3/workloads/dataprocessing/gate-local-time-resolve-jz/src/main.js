const MOD = 16777213;
const firstUtc = new Int32Array(3500);
const lastUtc = new Int32Array(3500);

function __workloadChecksum() {
  let digest = 17;
  for (let region = 0; region < 31; region++) {
    const spring = (65 + (region % 8)) * 1440 + 420;
    const autumn = (302 + (region % 6)) * 1440 + 360;
    for (let tr = 0; tr < 2; tr++) {
      const transition = tr === 0 ? spring : autumn;
      const base = transition - 2000;
      firstUtc.fill(-1);
      lastUtc.fill(-1);

      const startUtc = transition - 1700;
      const endUtc = transition + 1700;
      for (let utc = startUtc; utc <= endUtc; utc++) {
        const offset = utc >= spring && utc < autumn ? -240 : -300;
        const idx = utc + offset - base;
        if (firstUtc[idx] === -1) {
          firstUtc[idx] = utc;
        }
        lastUtc[idx] = utc;
      }

      for (let row = 0; row < 419; row++) {
        const delta = ((row * 119 + ((row / 37) | 0) * 31 + region * 9) % 3201) - 1600;
        const qIdx = 1700 + delta;
        const f = firstUtc[qIdx];
        let minutes = 19;
        if (f !== -1) {
          const matched = row % 3 === 0 ? lastUtc[qIdx] : f;
          minutes = (matched % 1440) + 73;
        }
        digest = (digest * 31 + minutes * 3 + (row % 17)) % MOD;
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
