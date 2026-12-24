const MOD = 16777213;
const freeLeft = new Int32Array(128);
const freeRight = new Int32Array(128);
const ownLeft = new Int32Array(71);
const ownRight = new Int32Array(71);

function __workloadChecksum() {
  let digest = 17;
  for (let volume = 0; volume < 31; volume++) {
    freeLeft[0] = 0;
    freeRight[0] = 640;
    let freeCount = 1;
    ownLeft.fill(-1);

    for (let event = 0; event < 1196; event++) {
      const handle = (event * 19 + ((event / 71) | 0) * 17 + volume * 11) % 71;
      if (ownLeft[handle] !== -1) {
        const rl = ownLeft[handle];
        const rr = ownRight[handle];
        ownLeft[handle] = -1;

        let pos = freeCount;
        while (pos > 0 && freeLeft[pos - 1] > rl) {
          freeLeft[pos] = freeLeft[pos - 1];
          freeRight[pos] = freeRight[pos - 1];
          pos--;
        }
        freeLeft[pos] = rl;
        freeRight[pos] = rr;
        freeCount++;

        let w = 0;
        for (let i = 0; i < freeCount; i++) {
          if (w > 0 && freeRight[w - 1] === freeLeft[i]) {
            freeRight[w - 1] = freeRight[i];
          } else {
            freeLeft[w] = freeLeft[i];
            freeRight[w] = freeRight[i];
            w++;
          }
        }
        freeCount = w;
      }

      if ((event + volume * 7) % 11 < 3) {
        digest = (digest * 31 + handle + 1) % MOD;
        continue;
      }

      const size = 2 + ((event * 31 + volume * 19 + ((event / 59) | 0) * 7) % 33);
      let start = -1;
      for (let i = 0; i < freeCount; i++) {
        const fl = freeLeft[i];
        const fr = freeRight[i];
        if (fr - fl >= size) {
          start = fl;
          ownLeft[handle] = fl;
          ownRight[handle] = fl + size;
          if (fl + size < fr) {
            freeLeft[i] = fl + size;
          } else {
            freeCount--;
            for (let j = i; j < freeCount; j++) {
              freeLeft[j] = freeLeft[j + 1];
              freeRight[j] = freeRight[j + 1];
            }
          }
          break;
        }
      }
      digest = (digest * 31 + 7 * (start + 1) + 13 * size + handle) % MOD;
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
