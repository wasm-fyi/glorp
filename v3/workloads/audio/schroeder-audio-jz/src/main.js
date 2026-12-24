const MOD = 16777213;
const LEFT_LEN = 389;
const RIGHT_LEN = 233;
const AP_LEN = 71;

const leftBuf = new Int32Array(LEFT_LEN);
const rightBuf = new Int32Array(RIGHT_LEN);
const apBuf = new Int32Array(AP_LEN);

function __workloadChecksum() {
  let result = 17;
  for (let room = 0; room < 19; room++) {
    for (let i = 0; i < LEFT_LEN; i++) leftBuf[i] = 0;
    for (let i = 0; i < RIGHT_LEN; i++) rightBuf[i] = 0;
    for (let i = 0; i < AP_LEN; i++) apBuf[i] = 0;
    let li = 0;
    let ri = 0;
    let ai = 0;
    const lgain = 23 + room;
    const rgain = 37 - room;
    for (let step = 0; step < 4900; step++) {
      let waveform = (((step * (19 + room) + ((step >> 5) * 11)) % 511) - 255) * 9;
      if (step % 317 < 3) {
        waveform += 3390;
      }
      const a = leftBuf[li];
      const b = rightBuf[ri];
      const c = apBuf[ai];
      leftBuf[li] = waveform + (((lgain * a) / 64) | 0);
      rightBuf[ri] = waveform + (((rgain * b) / 64) | 0);
      const comb = ((a + b) / 2) | 0;
      apBuf[ai] = comb + (((17 * c) / 32) | 0);
      const mixed = ((3 * waveform + 5 * (c - (((17 * comb) / 32) | 0))) / 8) | 0;
      li++;
      if (li === LEFT_LEN) li = 0;
      ri++;
      if (ri === RIGHT_LEN) ri = 0;
      ai++;
      if (ai === AP_LEN) ai = 0;
      if (step % 11 === 0) {
        result = (result * 31 + mixed + 16000) % MOD;
        if (result < 0) result += MOD;
      }
    }
  }
  return result >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
