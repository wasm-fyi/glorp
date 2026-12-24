const MOD = 16777213;
const STRIDE = 256;
const counts = new Int32Array(64);
const dates = new Int32Array(64 * STRIDE);
const balances = new Int32Array(64 * STRIDE);

function __workloadChecksum() {
  let digest = 17;
  for (let ledger = 0; ledger < 41; ledger++) {
    counts.fill(0);
    for (let k = 0; k < 64; k++) {
      balances[k << 8] = 0;
    }

    for (let event = 0; event < 2112; event++) {
      const key = (event * 13 + ((event / 21) | 0) * 17 + ledger * 19) & 63;
      const delta = ((event * 41 + ((event / 19) | 0) * 7 + ledger * 13) % 79) - 37;
      const cnt = counts[key];
      const base = key << 8;
      dates[base + cnt] = event;
      balances[base + cnt + 1] = balances[base + cnt] + delta;
      counts[key] = cnt + 1;
    }

    for (let query = 0; query < 132; query++) {
      const at = (query * 79 + ((query / 17) | 0) * 53 + ledger * 23) % 2112;
      const qBase = query * 3 + ledger * 7;
      for (let i = 0; i < 8; i++) {
        const key = (qBase + i * 13) & 63;
        const base = key << 8;
        let lo = 0;
        let hi = counts[key];
        while (lo < hi) {
          const mid = (lo + hi) >> 1;
          if (dates[base + mid] < at) {
            lo = mid + 1;
          } else {
            hi = mid;
          }
        }
        digest = (digest * 31 + 11 * key + balances[base + lo] + 50000) % MOD;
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
