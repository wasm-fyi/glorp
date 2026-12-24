const MOD = 16777213;
const qArrival = new Int32Array(24 * 64);
const qSize = new Int32Array(24 * 64);
const qHead = new Int32Array(24);
const qCount = new Int32Array(24);
const deficit = new Int32Array(24);
const sent = new Int32Array(24);
const discarded = new Int32Array(24);

function __workloadChecksum() {
  let digest = 17;
  for (let link = 0; link < 27; link++) {
    qHead.fill(0);
    qCount.fill(0);
    deficit.fill(0);
    sent.fill(0);
    discarded.fill(0);

    for (let tick = 0; tick < 553; tick++) {
      const tDiv7 = (tick / 7) | 0;
      for (let q = 0; q < 24; q++) {
        const arrivals = (17 * q + 19 * tick + 43 * tDiv7 + 23 * link) % 5;
        const base = q << 6;
        for (let req = 0; req < arrivals; req++) {
          const amount = 53 + ((37 * tick + 113 * q + 89 * req + 61 * link) % 1217);
          const cnt = qCount[q];
          if (cnt === 64) {
            discarded[q]++;
          } else {
            const idx = base + ((qHead[q] + cnt) & 63);
            qArrival[idx] = tick;
            qSize[idx] = amount;
            qCount[q] = cnt + 1;
          }
        }
      }

      let available = 6589 + ((137 * tick + 317 * link) % 5231);
      for (let i = 0; i < 24; i++) {
        const q = (tick + i) % 24;
        if (qCount[q] > 0) {
          deficit[q] += 170 + 59 * (q % 7) + (link % 17);
        }
        const base = q << 6;
        const maxLat = 17 + (q % 13);
        while (qCount[q] > 0) {
          const head = qHead[q];
          const idx = base + head;
          const arrival = qArrival[idx];
          const size = qSize[idx];
          const latency = tick - arrival;
          if (latency > maxLat) {
            discarded[q]++;
            qHead[q] = (head + 1) & 63;
            qCount[q]--;
            continue;
          }
          const lim = deficit[q] < available ? deficit[q] : available;
          if (size > lim) {
            break;
          }
          qHead[q] = (head + 1) & 63;
          qCount[q]--;
          deficit[q] -= size;
          available -= size;
          sent[q] += size;
          digest = (31 * digest + size + 13 * q + 7 * latency) % MOD;
        }
        if (qCount[q] === 0) {
          deficit[q] = 0;
        }
      }
    }

    for (let q = 0; q < 24; q++) {
      digest = (31 * digest + sent[q] + 11 * discarded[q] + 7 * qCount[q]) % MOD;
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
