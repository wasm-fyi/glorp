const MOD = 16777213;
const FRAMES = 1688;

const leftArr = new Int32Array(FRAMES);
const rightArr = new Int32Array(FRAMES);
const peaks = new Int32Array(FRAMES);

function __workloadChecksum() {
  let digest = 17;
  for (let take = 0; take < 31; take++) {
    const take31 = 31 * take;
    const take19 = 19 * take;
    const take17 = 17 * take;
    for (let sample = 0; sample < FRAMES; sample++) {
      const mid = 29 * (((17 * sample + 61 * ((sample / 43) | 0) + take31) % 1103) - 551);
      const side = 23 * (((7 * sample + take19) % 419) - 209);
      const transient = (sample + take17) % 97 < 3 ? 9130 : 0;
      const l = mid + side + transient;
      const r = mid - side + (transient >> 1);
      leftArr[sample] = l;
      rightArr[sample] = r;
      const al = l < 0 ? -l : l;
      const ar = r < 0 ? -r : r;
      peaks[sample] = al > ar ? al : ar;
    }
    let volume = 4096;
    for (let i = 0; i < 1664; i++) {
      let peak = peaks[i];
      for (let k = i + 1; k < i + 24; k++) {
        if (peaks[k] > peak) peak = peaks[k];
      }
      const denom = peak > 1 ? peak : 1;
      let target = ((4096 * 15800) / denom) | 0;
      if (target > 4096) target = 4096;
      if (target < volume) {
        volume = target;
      } else {
        volume = volume + (((target - volume + 21) / 22) | 0);
        if (volume > target) volume = target;
      }
      const l = ((leftArr[i] * volume) / 4096) | 0;
      const r = ((rightArr[i] * volume) / 4096) | 0;
      digest = (31 * digest + l + 3 * r + volume + 64000) % MOD;
      if (digest < 0) digest += MOD;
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
