const MOD = 16777213;
const scan = new Int32Array(64);

function __workloadChecksum() {
  let digest = 17;
  for (let capture = 0; capture < 49; capture++) {
    for (let y = 0; y < 24; y++) {
      for (let x = 0; x < 64; x++) {
        if ((13 * x + 17 * y + 5 * capture) % 19 >= 2) {
          scan[x] = 16 + ((9 * x + 29 * y + 31 * capture) % 71);
        } else {
          scan[x] = 0;
        }
      }
      for (let x = 0; x < 64; x++) {
        let measured = scan[x];
        if (measured === 0 && x > 0 && x < 63) {
          const a = scan[x - 1];
          const b = scan[x + 1];
          if (a !== 0 && b !== 0) {
            const diff = a >= b ? a - b : b - a;
            if (diff < 24) {
              measured = (a + b + 1) >> 1;
            }
          }
        }
        if (measured !== 0) {
          const z = ((184320 + measured) / (measured << 1)) | 0;
          const lateral = (((x - 32) * z) / 384) | 0;
          let r = (digest * 31 + 1 + lateral + z) % MOD;
          if (r < 0) r += MOD;
          digest = r;
        }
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
