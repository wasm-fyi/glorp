const MOD = 16777213;
const owners = new Int32Array(576);
const activeExpiry = new Int32Array(2401);
const activeStart = new Int32Array(2401);
const activeWidth = new Int32Array(2401);
const bucketHead = new Int32Array(5000);
const nodeToken = new Int32Array(5000);
const nodeNext = new Int32Array(5000);

function __workloadChecksum() {
  let digest = 17;
  for (let trace = 0; trace < 31; trace++) {
    owners.fill(0);
    activeExpiry.fill(0);
    bucketHead.fill(-1);
    let nodeCount = 0;

    for (let tick = 1; tick <= 2400; tick++) {
      let cur = bucketHead[tick];
      bucketHead[tick] = -1;
      while (cur !== -1) {
        const token = nodeToken[cur];
        cur = nodeNext[cur];
        if (activeExpiry[token] === tick) {
          activeExpiry[token] = 0;
          const st = activeStart[token];
          const en = st + activeWidth[token];
          for (let k = st; k < en; k++) {
            owners[k] = 0;
          }
          digest = (31 * digest + 3 * token + 19) % MOD;
        }
      }

      const action = (61 * tick + 17 * trace + ((tick / 19) | 0)) % 13;
      const prior = tick - 1 - ((13 * tick + 59 * trace) % 37);
      if (action < 2) {
        if (prior >= 1 && activeExpiry[prior] !== 0) {
          activeExpiry[prior] = 0;
          const st = activeStart[prior];
          const en = st + activeWidth[prior];
          for (let k = st; k < en; k++) {
            owners[k] = 0;
          }
          digest = (31 * digest + 7 * prior + 37) % MOD;
        } else {
          digest = (31 * digest + 17) % MOD;
        }
      } else if (action < 4) {
        if (prior >= 1 && activeExpiry[prior] !== 0) {
          const exp1 = activeExpiry[prior] + 1;
          const cand = tick + 3 + ((17 * tick + 31 * trace) % 49);
          const until = exp1 > cand ? exp1 : cand;
          activeExpiry[prior] = until;
          const n = nodeCount++;
          nodeToken[n] = prior;
          nodeNext[n] = bucketHead[until];
          bucketHead[until] = n;
          digest = (31 * digest + 5 * prior + until) % MOD;
        } else {
          digest = (31 * digest + 23) % MOD;
        }
      } else {
        const width = 1 + ((19 * tick + 3 * trace) % 23);
        const offset = (37 * tick + 11 * trace + 17 * ((tick / 71) | 0)) % (576 - width);
        const en = offset + width;
        let overlap = 0;
        for (let k = offset; k < en; k++) {
          if (owners[k] !== 0) overlap++;
        }
        if (overlap !== 0) {
          digest = (31 * digest + 13 * overlap + offset) % MOD;
        } else {
          const ttl = 5 + ((31 * tick + 13 * trace) % 41);
          const until = tick + ttl;
          for (let k = offset; k < en; k++) {
            owners[k] = tick;
          }
          activeExpiry[tick] = until;
          activeStart[tick] = offset;
          activeWidth[tick] = width;
          const n = nodeCount++;
          nodeToken[n] = tick;
          nodeNext[n] = bucketHead[until];
          bucketHead[until] = n;
          digest = (31 * digest + 11 * width + offset + ttl) % MOD;
        }
      }
    }

    for (let pos = 0; pos < 576; pos++) {
      digest = (31 * digest + owners[pos] + pos) % MOD;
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
