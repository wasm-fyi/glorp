const MOD = 16777213;
const adj = new Int32Array(32);
const reach = new Int32Array(32);

function __workloadChecksum() {
  let digest = 17;
  for (let plan = 0; plan < 371; plan++) {
    const thresh = 8 + (plan % 23);
    const plan41 = plan * 41;
    for (let source = 0; source < 32; source++) {
      let mask = 0;
      const s13 = source * 13 + plan41;
      for (let target = source + 1; target < 32; target++) {
        if ((s13 + target * 19 + source * target) % 83 < thresh) {
          mask |= 1 << target;
        }
      }
      adj[source] = mask;
    }

    for (let u = 31; u >= 0; u--) {
      const m = adj[u];
      let r = m;
      for (let v = u + 1; v < 32; v++) {
        if (((m >>> v) & 1) !== 0) {
          r |= reach[v];
        }
      }
      reach[u] = r;
    }

    for (let step = 0; step < 32; step++) {
      const m = adj[step];
      if (m === 0) continue;
      let indirect = 0;
      for (let dep = step + 1; dep < 32; dep++) {
        if (((m >>> dep) & 1) !== 0) {
          indirect |= reach[dep];
        }
      }
      const essential = m & ~indirect;
      for (let target = step + 1; target < 32; target++) {
        if (((essential >>> target) & 1) !== 0) {
          digest = (digest * 31 + 11 * step + 17 * target) % MOD;
        }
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
