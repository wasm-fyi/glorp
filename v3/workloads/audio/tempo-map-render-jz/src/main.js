const MOD = 16777213;
const SEGS = 73;

const startTicks = new Int32Array(SEGS);
const rates = new Int32Array(SEGS);
const elapsed = new Float64Array(SEGS);

function __workloadChecksum() {
  let checksum = 17;
  for (let sequence = 0; sequence < 29; sequence++) {
    startTicks[0] = 0;
    let accTick = 0;
    for (let n = 1; n < SEGS; n++) {
      accTick += 41 + ((151 * n + 37 * sequence) % 487);
      startTicks[n] = accTick;
    }
    for (let n = 0; n < SEGS; n++) {
      rates[n] = 240000 + ((6713 * n + 11807 * sequence) % 700000);
    }
    elapsed[0] = 0.0;
    let accTime = 0.0;
    for (let n = 0; n < SEGS - 1; n++) {
      accTime += (startTicks[n + 1] - startTicks[n]) * rates[n];
      elapsed[n + 1] = accTime;
    }
    let tick = 0;
    let segment = 0;
    for (let event = 0; event < 369; event++) {
      tick += 3 + ((17 * event + 13 * sequence + 31 * ((event / 21) | 0)) % 71);
      while (segment + 1 < SEGS && startTicks[segment + 1] <= tick) {
        segment++;
      }
      const preciseTime = elapsed[segment] + (tick - startTicks[segment]) * rates[segment];
      const micros = Math.floor(preciseTime / 480.0);
      const fraction = (preciseTime - micros * 480.0) | 0;
      const microsMod = (micros % 100003) | 0;
      const voice = (31 * event + 17 * sequence) % 163;
      checksum = (31 * checksum + microsMod + 7 * voice + 13 * segment + fraction) % MOD;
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
