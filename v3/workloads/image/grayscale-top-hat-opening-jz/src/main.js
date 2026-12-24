const MOD = 16777213;
const W = 112;
const H = 80;
const orig = new Int32Array(W * H);
const bufA = new Int32Array(W * H);
const bufB = new Int32Array(W * H);

function __workloadChecksum() {
  let digest = 17;
  for (let scene = 0; scene < 26; scene++) {
    const s17 = 17 * scene;
    const s13 = 13 * scene;
    for (let y = 0; y < H; y++) {
      const rowOff = y * W;
      const y11 = 11 * ((y / 17) | 0);
      const y7 = 7 * y;
      const y43 = 43 * y + s17;
      for (let x = 0; x < W; x++) {
        let v = (y7 + 3 * x + y11 * ((x / 9) | 0)) % 181;
        if ((y43 + 61 * x) % 53 < 7) v += 61;
        v += (s13 + y + x) % 13;
        orig[rowOff + x] = v;
      }
    }

    const radius = 2 + (scene % 6);

    // Horizontal min: orig -> bufA
    for (let y = 0; y < H; y++) {
      const rowOff = y * W;
      for (let x = 0; x < W; x++) {
        let lo = x - radius;
        if (lo < 0) lo = 0;
        let hi = x + radius;
        if (hi >= W) hi = W - 1;
        let best = orig[rowOff + lo];
        for (let k = lo + 1; k <= hi; k++) {
          const val = orig[rowOff + k];
          if (val < best) best = val;
        }
        bufA[rowOff + x] = best;
      }
    }

    // Vertical min: bufA -> bufB
    for (let y = 0; y < H; y++) {
      let lo = y - radius;
      if (lo < 0) lo = 0;
      let hi = y + radius;
      if (hi >= H) hi = H - 1;
      const dstOff = y * W;
      for (let x = 0; x < W; x++) {
        let best = bufA[lo * W + x];
        for (let k = lo + 1; k <= hi; k++) {
          const val = bufA[k * W + x];
          if (val < best) best = val;
        }
        bufB[dstOff + x] = best;
      }
    }

    // Horizontal max: bufB -> bufA
    for (let y = 0; y < H; y++) {
      const rowOff = y * W;
      for (let x = 0; x < W; x++) {
        let lo = x - radius;
        if (lo < 0) lo = 0;
        let hi = x + radius;
        if (hi >= W) hi = W - 1;
        let best = bufB[rowOff + lo];
        for (let k = lo + 1; k <= hi; k++) {
          const val = bufB[rowOff + k];
          if (val > best) best = val;
        }
        bufA[rowOff + x] = best;
      }
    }

    // Vertical max: bufA -> bufB
    for (let y = 0; y < H; y++) {
      let lo = y - radius;
      if (lo < 0) lo = 0;
      let hi = y + radius;
      if (hi >= H) hi = H - 1;
      const dstOff = y * W;
      for (let x = 0; x < W; x++) {
        let best = bufA[lo * W + x];
        for (let k = lo + 1; k <= hi; k++) {
          const val = bufA[k * W + x];
          if (val > best) best = val;
        }
        bufB[dstOff + x] = best;
      }
    }

    for (let idx = 0; idx < W * H; idx++) {
      digest = (31 * digest + 11 * (orig[idx] - bufB[idx]) + (idx % 31)) % MOD;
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
