const HEAP_CAP = 256;
const heapExp = new Int32Array(5 * HEAP_CAP);
const heapLot = new Int32Array(5 * HEAP_CAP);
const heapUnits = new Int32Array(5 * HEAP_CAP);
const heapSize = new Int32Array(5);

function heapPush(p, exp, lot, units) {
  const base = p * HEAP_CAP;
  let i = heapSize[p];
  heapSize[p] = i + 1;
  while (i > 0) {
    const parent = (i - 1) >> 1;
    const pExp = heapExp[base + parent];
    const pLot = heapLot[base + parent];
    if (exp < pExp || (exp === pExp && lot < pLot)) {
      heapExp[base + i] = pExp;
      heapLot[base + i] = pLot;
      heapUnits[base + i] = heapUnits[base + parent];
      i = parent;
    } else {
      break;
    }
  }
  heapExp[base + i] = exp;
  heapLot[base + i] = lot;
  heapUnits[base + i] = units;
}

function heapPop(p) {
  const base = p * HEAP_CAP;
  const n = heapSize[p] - 1;
  heapSize[p] = n;
  if (n > 0) {
    const lastExp = heapExp[base + n];
    const lastLot = heapLot[base + n];
    const lastUnits = heapUnits[base + n];
    let i = 0;
    while (true) {
      const left = (i << 1) + 1;
      if (left >= n) break;
      let smallest = left;
      const right = left + 1;
      if (right < n) {
        const lExp = heapExp[base + left];
        const rExp = heapExp[base + right];
        if (rExp < lExp || (rExp === lExp && heapLot[base + right] < heapLot[base + left])) {
          smallest = right;
        }
      }
      const sExp = heapExp[base + smallest];
      const sLot = heapLot[base + smallest];
      if (sExp < lastExp || (sExp === lastExp && sLot < lastLot)) {
        heapExp[base + i] = sExp;
        heapLot[base + i] = sLot;
        heapUnits[base + i] = heapUnits[base + smallest];
        i = smallest;
      } else {
        break;
      }
    }
    heapExp[base + i] = lastExp;
    heapLot[base + i] = lastLot;
    heapUnits[base + i] = lastUnits;
  }
}

function __workloadChecksum() {
  let digest = 17;
  for (let shipment = 0; shipment < 43; shipment++) {
    let nextLot = 0;
    let spoiled = 0;
    heapSize.fill(0);
    for (let day = 0; day < 76; day++) {
      if (day < 65 && (day & 3) !== 3) {
        const lanes = (day + shipment) % 7 < 2 ? 2 : 1;
        for (let lane = 0; lane < lanes; lane++) {
          const units = 5 + ((day * 7 + lane * 13 + shipment * 3) % 29);
          const expires = day + 2 + ((day * 11 + lane * 7 + shipment * 17) % 12);
          const product = (day * 3 + lane * 7 + shipment) % 5;
          heapPush(product, expires, nextLot, units);
          nextLot++;
        }
      }
      for (let p = 0; p < 5; p++) {
        const base = p * HEAP_CAP;
        while (heapSize[p] > 0 && heapExp[base] < day) {
          spoiled += heapUnits[base];
          heapPop(p);
        }
      }
      const product = (day * 3 + ((day / 9) | 0) + shipment * 7) % 5;
      let unfilled = (day * 31 + shipment * 11) % 23;
      const base = product * HEAP_CAP;
      while (unfilled > 0 && heapSize[product] > 0) {
        const lot = heapLot[base];
        const units = heapUnits[base];
        const used = unfilled < units ? unfilled : units;
        unfilled -= used;
        if (used < units) {
          heapUnits[base] = units - used;
        } else {
          heapPop(product);
        }
        digest = (digest * 31 + 7 * lot + 3 * used + 11 * product) % 16777213;
      }
      digest = (digest * 31 + 27 * unfilled + spoiled + day) % 16777213;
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
