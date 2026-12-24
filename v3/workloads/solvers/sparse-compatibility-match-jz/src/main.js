const MOD = 16777213;
const STATES = 512;

const states = new Uint8Array(STATES);
const popcount = new Uint8Array(STATES);
const choices = new Int32Array(9);

function __workloadChecksum() {
  popcount[0] = 0;
  for (let m = 1; m < STATES; m++) {
    popcount[m] = popcount[m >> 1] + (m & 1);
  }
  let digest = 17;
  for (let load = 0; load < 628; load++) {
    for (let m = 0; m < STATES; m++) {
      states[m] = 0;
    }
    states[0] = 1;
    const loadDiv31 = (load / 31) | 0;
    const load3 = 3 * load;
    for (let item = 0; item < 12; item++) {
      let nChoices = 0;
      for (let crate = 0; crate < 9; crate++) {
        if ((7 * item + 19 * crate + load3 + item * crate) % 43 < 6 + ((loadDiv31 + crate) % 12)) {
          choices[nChoices++] = 1 << crate;
        }
      }
      if (nChoices > 0) {
        for (let used = STATES - 1; used >= 0; used--) {
          if (states[used] === 0) continue;
          for (let c = 0; c < nChoices; c++) {
            const bit = choices[c];
            if ((used & bit) === 0) {
              states[used | bit] = 1;
            }
          }
        }
      }
      let placed = 0;
      for (let m = 0; m < STATES; m++) {
        if (states[m] !== 0) {
          const pc = popcount[m];
          if (pc > placed) placed = pc;
        }
      }
      digest = (digest * 31 + 7 * placed + item) % MOD;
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
