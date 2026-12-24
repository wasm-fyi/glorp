const SIZE = 1536;
const MOD = 16777213;

const stored = new Int32Array(SIZE);
const capacity = new Int32Array(SIZE);
const overflow = new Int32Array(SIZE);
const exported = new Int32Array(SIZE);
const inflow = new Int32Array(SIZE);

function __workloadChecksum() {
  for (let i = 0; i < SIZE; i++) {
    stored[i] = 14 + ((11 * i) % 95);
    capacity[i] = 130 + ((17 * i) % 113);
    overflow[i] = 0;
    exported[i] = 0;
  }
  let checksum = 17;
  for (let tick = 0; tick < 72; tick++) {
    for (let i = 0; i < SIZE; i++) {
      inflow[i] = 0;
    }
    for (let i = 0; i < SIZE; i++) {
      const rain = (13 * tick + 19 * i + 7 * ((i / 17) | 0)) % 41;
      let water = stored[i] + rain - ((i + tick) % 5);
      if (water < 0) water = 0;
      const cap = capacity[i];
      let spill = water - cap;
      if (spill < 0) spill = 0;
      overflow[i] += spill;
      let release = spill;
      if (water > (cap >> 1)) {
        release += 8 + (i % 19) + (i % 9);
      }
      stored[i] = water - release;
      if (i % 23 !== 0) {
        inflow[(29 * i + 17) % SIZE] += release;
      } else {
        exported[i] += release;
      }
    }
    let digest = 17 + tick;
    for (let i = 0; i < SIZE; i++) {
      const s = stored[i] + inflow[i];
      stored[i] = s;
      digest = (31 * digest + 5 * s + 7 * exported[i] + 3 * overflow[i]) % MOD;
    }
    checksum = (31 * checksum + digest) % MOD;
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
