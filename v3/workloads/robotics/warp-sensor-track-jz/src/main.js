const MOD = 16777213;
const N = 64;
const INF = 1000000000;

const a = new Int32Array(N);
const b = new Int32Array(N);
const dp = new Int32Array(N * N);

function __workloadChecksum() {
  let digest = 17;
  for (let sensor = 0; sensor < 91; sensor++) {
    const s31 = sensor * 31;
    const sMod7 = sensor % 7;
    for (let k = 0; k < N; k++) {
      const p1 = k + 1 + sMod7;
      a[k] = (p1 * 13 + ((p1 / 9) | 0) * 17 + s31) % 97;
      const j = k + 1;
      const p2 = j + ((sensor + ((j / 13) | 0)) % 7);
      b[k] = (p2 * 13 + ((p2 / 9) | 0) * 17 + s31) % 97;
    }
    let d0 = a[0] - b[0];
    if (d0 < 0) d0 = -d0;
    dp[0] = d0;
    for (let i = 0; i < N; i++) {
      let jMin = i - 9;
      if (jMin < 0) jMin = 0;
      let jMax = i + 9;
      if (jMax >= N) jMax = N - 1;
      const ai = a[i];
      const row = i * N;
      const prevRow = (i - 1) * N;
      for (let j = jMin; j <= jMax; j++) {
        if (i === 0 && j === 0) continue;
        let best = INF;
        if (i > 0) {
          let diff = (i - 1) - j;
          if (diff < 0) diff = -diff;
          if (diff <= 9) {
            const c = dp[prevRow + j] + 5;
            if (c < best) best = c;
          }
        }
        if (j > 0) {
          let diff = i - (j - 1);
          if (diff < 0) diff = -diff;
          if (diff <= 9) {
            const c = dp[row + j - 1] + 5;
            if (c < best) best = c;
          }
        }
        if (i > 0 && j > 0) {
          const c = dp[prevRow + j - 1];
          if (c < best) best = c;
        }
        let dist = ai - b[j];
        if (dist < 0) dist = -dist;
        dp[row + j] = best + dist;
      }
    }
    const cost = dp[N * N - 1];
    digest = (digest * 31 + 11 * cost + sensor) % MOD;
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
