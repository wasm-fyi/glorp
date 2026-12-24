const MOD = 16777213;
const pageBuf = new Uint8Array(8192);

function __workloadChecksum() {
  let digest = 17;
  for (let transaction = 0; transaction < 107; transaction++) {
    let positions = 0;
    const tx11 = 11 * transaction;
    const tx13 = 13 * transaction;
    const tx59 = 59 * transaction;
    for (let slot = 0; slot < 143; slot++) {
      if ((37 * slot + tx11 + ((slot / 7) | 0)) % 59 >= 17) {
        const size = 8 + ((37 * slot + tx13 + ((slot / 11) | 0)) % 47);
        digest = (31 * digest + slot + 11 * positions + size) % MOD;
        const base = 17 * slot + tx59;
        const step = 29 + slot;
        for (let i = 0; i < size; i++) {
          pageBuf[positions + i] = (base + step * i) % 251;
        }
        positions += size;
      }
    }
    for (let i = 0; i < positions; i++) {
      digest = (31 * digest + pageBuf[i] + (i % 97)) % MOD;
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
