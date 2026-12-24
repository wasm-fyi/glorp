const MOD = 16777213;
const selected = new Uint8Array(11500);

function __workloadChecksum() {
  let digest = 17;
  for (let request = 0; request < 551; request++) {
    const size = 1700 + ((31 * request + ((request / 17) | 0) * 41) % 9711);
    for (let k = 0; k < size; k++) {
      selected[k] = 0;
    }
    let valid = 0;
    const modBase = size + 870;
    for (let i = 0; i < 37; i++) {
      const span = 17 + ((43 * i + 7 * request) % 510);
      let start = (187 * i + 301 * request) % modBase;
      let end = 0;
      if ((i + request) % 13 === 1) {
        start = size - span;
        end = size;
      } else if ((i - request) % 11 === 0) {
        end = size;
      } else {
        end = start + span;
        if (end > size) end = size;
      }
      if (start < size) {
        if (start < 0) start = 0;
        for (let k = start; k < end; k++) {
          selected[k] = 1;
        }
        valid++;
      }
    }

    let pos = 0;
    while (pos < size) {
      if (selected[pos] === 1) {
        const offset = pos;
        while (pos < size && selected[pos] === 1) {
          pos++;
        }
        const length = pos - offset;
        digest = (digest * 31 + 3 * offset + 7 * length) % MOD;
      } else {
        pos++;
      }
    }
    digest = (digest * 31 + size + valid) % MOD;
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
