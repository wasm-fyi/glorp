const MOD = 16777213;
const sig = new Int32Array(32);

function __workloadChecksum() {
  let digest = 17;
  for (let order = 0; order < 131; order++) {
    const pages = 5 + ((order * 47 + ((order / 7) | 0) * 31) % 158);
    const limit = order % 5 < 2 ? 24 : 32;
    const flip = order % 3 === 1;
    for (let start = 1; start <= pages; start += limit) {
      let end = start + limit;
      if (end > pages + 1) end = pages + 1;
      let len = 0;
      for (let p = start; p < end; p++) {
        sig[len++] = p;
      }
      const pad = (4 - (len & 3)) & 3;
      for (let k = 0; k < pad; k++) {
        sig[len++] = 0;
      }
      let lo = 0;
      let hi = len - 1;
      while (lo < hi) {
        const p0 = sig[hi--];
        const p1 = sig[lo++];
        let p2 = sig[lo++];
        let p3 = sig[hi--];
        if (flip) {
          const tmp = p2;
          p2 = p3;
          p3 = tmp;
        }
        digest = (digest * 31 + p0 * 5) % MOD;
        digest = (digest * 31 + p1 * 5 + 1) % MOD;
        digest = (digest * 31 + p2 * 5 + 2) % MOD;
        digest = (digest * 31 + p3 * 5 + 3) % MOD;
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
