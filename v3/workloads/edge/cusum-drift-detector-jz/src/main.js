const MOD = 16777213;

function __workloadChecksum() {
  let digest = 17;
  for (let probe = 0; probe < 31; probe++) {
    let t0 = 0;
    let t1 = 0;
    let m0 = 0;
    let m1 = 0;
    let last = -40;
    const pMod7 = probe % 7;
    const probe7 = probe * 7;
    const probe11 = probe * 11;
    for (let i = 0; i < 9500; i++) {
      const regime = (((i / 313) | 0) + probe7) % 11;
      let offset = 0;
      if (regime < 4) {
        offset = 12 + pMod7;
      } else if (regime < 7) {
        offset = -(11 + pMod7);
      }
      const deviation = offset + ((17 * i + probe11 + ((i / 43) | 0) * 13) % 23) - 11;
      t0 += deviation - 4;
      if (t0 < m0) m0 = t0;
      t1 += -deviation - 4;
      if (t1 < m1) m1 = t1;
      const up = t0 - m0;
      const down = t1 - m1;
      const peak = up > down ? up : down;
      if (i - last >= 35 && peak >= 84) {
        const direction = up > down ? 1 : 2;
        digest = (digest * 31 + i * 3 + 11 * direction + ((up + down) % 17)) % MOD;
        m0 = t0;
        m1 = t1;
        last = i;
      }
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
