const weights = new Int32Array(41);
const integral = new Int32Array(41);

function __workloadChecksum() {
  let digest = 17;
  for (let meter = 0; meter < 57; meter++) {
    weights[0] = 0;
    integral[0] = 0;
    const slope = 5 + (meter % 17);
    for (let i = 0; i < 40; i++) {
      const val = 70 + i * slope + ((37 * i + 13 * meter) % 47) - 23;
      const count = 1 + ((13 * i + 7 * meter) % 12);
      weights[i + 1] = weights[i] + count;
      integral[i + 1] = integral[i] + val * count;
    }
    for (let index = 0; index < 40; index++) {
      let bestN = 0;
      let bestD = 1;
      for (let start = 0; start <= index; start++) {
        let minN = integral[index + 1] - integral[start];
        let minD = weights[index + 1] - weights[start];
        for (let end = index + 2; end <= 40; end++) {
          const n = integral[end] - integral[start];
          const d = weights[end] - weights[start];
          if (n * minD < minN * d) {
            minN = n;
            minD = d;
          }
        }
        if (start === 0 || minN * bestD > bestN * minD) {
          bestN = minN;
          bestD = minD;
        }
      }
      const fitted128 = ((128 * bestN) / bestD) | 0;
      digest = (digest * 31 + 7 * fitted128 + 11 * index) % 16777213;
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
