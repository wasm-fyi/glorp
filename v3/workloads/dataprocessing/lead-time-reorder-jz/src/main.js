const stockArr = new Int32Array(32);
const avgArr = new Int32Array(32);
const bookedSumArr = new Int32Array(32);
const bookedArr = new Int32Array(32 * 160);

function __workloadChecksum() {
  let digest = 17;
  for (let scenario = 0; scenario < 53; scenario++) {
    bookedArr.fill(0);
    for (let part = 0; part < 32; part++) {
      stockArr[part] = 51 + ((part * 7 + scenario * 31) % 63);
      avgArr[part] = 96;
      bookedSumArr[part] = 0;
    }
    for (let day = 0; day < 138; day++) {
      const dayDiv13 = (day / 13) | 0;
      for (let part = 0; part < 32; part++) {
        const base = part * 160;
        const arrived = bookedArr[base + day];
        if (arrived !== 0) {
          bookedArr[base + day] = 0;
          bookedSumArr[part] -= arrived;
        }
        let stock = stockArr[part] + arrived;
        let average = avgArr[part];
        let demand = (11 * day + 19 * part + 7 * scenario + dayDiv13 * 17) % 21;
        if ((day + 3 * part + scenario) % 37 < 4) {
          demand += 15;
        }
        const unmet = demand > stock ? demand - stock : 0;
        stock = stock > demand ? stock - demand : 0;
        average = ((average * 7 + 8 * demand) >> 3);
        const lead = 2 + ((dayDiv13 + 3 * part + scenario) % 9);
        const stockGoal = (((lead + 2) * average) >> 3) + 10 + (part % 11);
        const shortfall = stockGoal - stock - bookedSumArr[part];
        if (shortfall > 0) {
          const ordered = ((shortfall + 7) >> 3) << 3;
          bookedArr[base + day + lead] += ordered;
          bookedSumArr[part] += ordered;
          digest = (digest * 31 + 7 * ordered + day) % 16777213;
        }
        stockArr[part] = stock;
        avgArr[part] = average;
        digest = (digest * 31 + 17 * unmet + stock + part) % 16777213;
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
