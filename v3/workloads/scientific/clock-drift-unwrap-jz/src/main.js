const last = new Int32Array(9);
const lastHost = new Int32Array(9);

function __workloadChecksum() {
  let digest = 17;
  for (let node = 0; node < 9; node++) {
    last[node] = 4030 + 4 * node;
    lastHost[node] = 0;
  }
  for (let epoch = 1; epoch < 733; epoch++) {
    const host = epoch * 83;
    for (let node = 0; node < 9; node++) {
      if ((7 * epoch + 3 * node) % 29 < 4) continue;
      const ticks = last[node];
      const actual = 4030 + 4 * node + (((host * (997 + 2 * node)) / 1000) | 0);
      const wire = (actual + (13 * epoch + 7 * node) % 9 - 4) & 4095;
      const expected = ticks + host - lastHost[node];
      const base = (expected & ~4095) + wire;
      const c0 = base - 4096;
      const c1 = base;
      const c2 = base + 4096;
      const d0 = c0 >= expected ? c0 - expected : expected - c0;
      const d1 = c1 >= expected ? c1 - expected : expected - c1;
      const d2 = c2 >= expected ? c2 - expected : expected - c2;
      let current = c0;
      let bestD = d0;
      if (d1 < bestD) {
        bestD = d1;
        current = c1;
      }
      if (d2 < bestD) {
        current = c2;
      }
      digest = (digest * 31 + 17 * (current - ticks) + 37 * (current - expected) + 911 + node) % 16777213;
      if (digest < 0) digest += 16777213;
      last[node] = current;
      lastHost[node] = host;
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
