const MOD = 16777213;
const N = 640;
const state = new Int32Array(N);
const links = new Int32Array(N + 1);
const diagonal = new Int32Array(N);
const coupling = new Int32Array(N);
const forwarded = new Int32Array(N);

function __workloadChecksum() {
  let checksum = 17;
  for (let experiment = 0; experiment < 34; experiment++) {
    for (let x = 0; x < N; x++) {
      state[x] = 2000 + ((37 * x + 23 * experiment + 53 * ((x / 11) | 0)) % 331);
    }
    for (let i = 0; i <= N; i++) {
      links[i] = 12 + ((7 * i + 61 * experiment + 19 * ((i / 31) | 0)) % 57);
    }

    let prevCoup = 0;
    for (let x = 0; x < N; x++) {
      const left = links[x];
      const right = links[x + 1];
      const pivot = 256 + left + right - ((left * prevCoup) >> 12);
      diagonal[x] = pivot;
      prevCoup = ((right << 12) / pivot) | 0;
      coupling[x] = prevCoup;
    }

    for (let instant = 0; instant < 76; instant++) {
      const mult = (instant % 11) + 4;
      const condBase = 29 * instant + 31 * experiment;
      const leftBound = links[0] * (1997 + ((17 * instant + 71 * experiment) % 493));
      const rightBound = links[N] * (1884 + ((11 * instant + 19 * experiment) % 421));

      let prevFwd = 0;
      for (let x = 0; x < N; x++) {
        let rhs = state[x] << 8;
        if ((x + condBase) % 79 < 17) {
          rhs += ((x % 31) + 23) * mult;
        }
        if (x === 0) rhs += leftBound;
        if (x === N - 1) rhs += rightBound;
        prevFwd = ((rhs + links[x] * prevFwd) / diagonal[x]) | 0;
        forwarded[x] = prevFwd;
      }

      let cooled = 0;
      for (let x = N - 1; x >= 0; x--) {
        cooled = forwarded[x] + ((coupling[x] * cooled) >> 12);
        state[x] = cooled;
      }

      for (let x = 0; x < N; x += 9) {
        checksum = (31 * checksum + state[x] + 7 * x) % MOD;
      }
    }
  }
  return checksum >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
