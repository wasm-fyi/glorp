const MOD = 16777213;
const SAMPLES = 1155;

const values = new Int32Array(SAMPLES);

function __workloadChecksum() {
  let digest = 17;
  for (let track = 0; track < 41; track++) {
    const t7 = 7 * track;
    for (let sample = 0; sample < SAMPLES; sample++) {
      const period = (sample + t7) % 89;
      const rev = 88 - period;
      const triangle = period < rev ? period : rev;
      let v = 23 * triangle + ((((sample / 61) | 0) * 7 + track) % 29);
      if (sample % 79 === track) {
        v += 800;
      }
      values[sample] = v;
    }
    let selX = 0;
    let selY = values[0];
    for (let start = 1; start < 1153; start += 18) {
      const succStart = start + 18;
      let succEnd = succStart + 18;
      if (succEnd > SAMPLES) succEnd = SAMPLES;
      const count = succEnd - succStart;
      let sumX = 0;
      let sumY = 0;
      for (let i = succStart; i < succEnd; i++) {
        sumX += i;
        sumY += values[i];
      }
      const dxC = sumX - count * selX;
      const dyC = sumY - count * selY;
      let bestX = start;
      let bestY = values[start];
      let bestArea = -1;
      for (let i = start; i < start + 18; i++) {
        const y = values[i];
        let area = (i - selX) * dyC - (y - selY) * dxC;
        if (area < 0) area = -area;
        if (area > bestArea) {
          bestArea = area;
          bestX = i;
          bestY = y;
        }
      }
      selX = bestX;
      selY = bestY;
      digest = (digest * 31 + selX * 7 + selY) % MOD;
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
