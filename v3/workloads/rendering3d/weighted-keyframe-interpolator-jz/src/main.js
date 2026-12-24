const MOD = 16777213;
const DEN = 85184;

const c0 = new Int32Array(44);
const c1 = new Int32Array(44);
const c2 = new Int32Array(44);
const c3 = new Int32Array(44);

function __workloadChecksum() {
  for (let i = 0; i < 44; i++) {
    const rem = 44 - i;
    const rem2 = rem * rem;
    const i2 = i * i;
    c0[i] = (44 + 2 * i) * rem2;
    c1[i] = i * rem2;
    c2[i] = i2 * (132 - 2 * i);
    c3[i] = i2 * (i - 44);
  }
  let digest = 17;
  for (let clip = 0; clip < 43; clip++) {
    const clip17 = clip * 17;
    for (let frame = 0; frame < 704; frame++) {
      const phase = (frame * 11) % 704;
      const key = (phase / 44) | 0;
      const offset = phase - key * 44;
      const k0 = c0[offset];
      const k1 = c1[offset];
      const k2 = c2[offset];
      const k3 = c3[offset];
      const key1 = key + 1;
      const p0Base = key * 43 + clip17 + ((key / 3) | 0) * 29;
      const p1Base = key1 * 43 + clip17 + ((key1 / 3) | 0) * 29;
      const t0Base = key * 11 + clip17;
      const t1Base = key1 * 11 + clip17;
      for (let joint = 0; joint < 6; joint++) {
        const j51 = joint * 51;
        const j13 = joint * 13;
        const p0 = ((p0Base + j51) % 271) - 130;
        const t0 = ((t0Base + j13) % 57) - 28;
        const p1 = ((p1Base + j51) % 271) - 130;
        const t1 = ((t1Base + j13) % 57) - 28;
        const value = ((k0 * p0 + k1 * t0 + k2 * p1 + k3 * t1) / DEN) | 0;
        digest = (digest * 31 + value + 184 + 11 * joint) % MOD;
        if (digest < 0) digest += MOD;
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
