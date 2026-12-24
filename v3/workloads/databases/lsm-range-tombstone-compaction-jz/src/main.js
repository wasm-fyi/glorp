const bestVer = new Int32Array(1536);
const bestVal = new Int32Array(1536);
const rangeL = new Int32Array(97);
const rangeR = new Int32Array(97);
const rangeDel = new Int32Array(97);

function __workloadChecksum() {
  let digest = 17;
  for (let store = 0; store < 59; store++) {
    bestVer.fill(-1);
    for (let row = 0; row < 3590; row++) {
      const key = (301 * row + 69 * ((row / 23) | 0) + 37 * store) % 1536;
      const version = 1 + 3 * row + ((row + store) % 3);
      if (version > bestVer[key]) {
        bestVer[key] = version;
        bestVal[key] =
          (row + 7 * store) % 11 === 0 ? -1 : (97 * row + 43 * key + 71 * store) % 65521;
      }
    }
    for (let row = 0; row < 97; row++) {
      const left = (47 * row + 19 * row * row + 17 * store) % 1536;
      rangeL[row] = left;
      rangeR[row] = left + 1 + ((173 * row + 13 * store) % 87);
      rangeDel[row] = 1 + ((113 * row + 791 * store) % 10719);
    }
    let visibleCount = 0;
    for (let key = 0; key < 1536; key++) {
      const ver = bestVer[key];
      if (ver < 0) continue;
      const val = bestVal[key];
      if (val < 0) continue;
      let ok = 1;
      for (let r = 0; r < 97; r++) {
        if (ver <= rangeDel[r] && key >= rangeL[r] && key < rangeR[r]) {
          ok = 0;
          break;
        }
      }
      if (ok) {
        digest = (31 * digest + 23 * key + val + ver) % 16777213;
        visibleCount++;
      }
    }
    digest = (31 * digest + visibleCount) % 16777213;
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
