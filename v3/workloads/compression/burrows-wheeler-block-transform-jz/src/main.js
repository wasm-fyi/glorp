const data = new Uint8Array(512);
const order = new Int32Array(512);
const tmpOrder = new Int32Array(512);
const rank = new Int32Array(512);
const tmpRank = new Int32Array(512);
const counts = new Int32Array(512);

function __workloadChecksum() {
  let digest = 17;
  for (let block = 0; block < 211; block++) {
    const length = 257 + (137 * block + 71 * ((block / 7) | 0)) % 255;
    for (let r = 0; r < length - 1; r++) {
      const q = (r / 31) | 0;
      const rem = r - q * 31;
      data[r] = 21 + (q * 29 + 37 * block + rem * (1 + q % 5)) % 97;
    }
    data[length - 1] = 0;

    for (let i = 0; i < 128; i++) counts[i] = 0;
    for (let i = 0; i < length; i++) {
      const c = data[i] | 0;
      counts[c] = (counts[c] + 1) | 0;
    }
    for (let i = 1; i < 128; i++) counts[i] = (counts[i] + counts[i - 1]) | 0;
    for (let i = length - 1; i >= 0; i--) {
      const c = data[i] | 0;
      const pos = (counts[c] - 1) | 0;
      counts[c] = pos;
      order[pos] = i;
    }
    rank[order[0] | 0] = 0;
    let classes = 1;
    for (let i = 1; i < length; i++) {
      const cur = order[i] | 0;
      const prev = order[i - 1] | 0;
      if (data[cur] !== data[prev]) classes += 1;
      rank[cur] = classes - 1;
    }

    for (let k = 1; k < length && classes < length; k <<= 1) {
      for (let i = 0; i < length; i++) {
        let idx = (order[i] | 0) - k;
        if (idx < 0) idx += length;
        tmpOrder[i] = idx;
      }
      for (let i = 0; i < classes; i++) counts[i] = 0;
      for (let i = 0; i < length; i++) {
        const r = rank[tmpOrder[i] | 0] | 0;
        counts[r] = (counts[r] + 1) | 0;
      }
      for (let i = 1; i < classes; i++) counts[i] = (counts[i] + counts[i - 1]) | 0;
      for (let i = length - 1; i >= 0; i--) {
        const idx = tmpOrder[i] | 0;
        const r = rank[idx] | 0;
        const pos = (counts[r] - 1) | 0;
        counts[r] = pos;
        order[pos] = idx;
      }
      tmpRank[order[0] | 0] = 0;
      let newClasses = 1;
      for (let i = 1; i < length; i++) {
        const cur = order[i] | 0;
        const prev = order[i - 1] | 0;
        let cur2 = cur + k;
        if (cur2 >= length) cur2 -= length;
        let prev2 = prev + k;
        if (prev2 >= length) prev2 -= length;
        if (rank[cur] !== rank[prev] || rank[cur2] !== rank[prev2]) {
          newClasses += 1;
        }
        tmpRank[cur] = newClasses - 1;
      }
      for (let i = 0; i < length; i++) rank[i] = tmpRank[i] | 0;
      classes = newClasses;
    }

    let zeroPos = 0;
    for (let i = 0; i < length; i++) {
      if (order[i] === 0) {
        zeroPos = i;
        break;
      }
    }
    digest = (31 * digest + zeroPos) % 16777213;
    for (let i = 0; i < length; i++) {
      const row = order[i];
      const prevIdx = row === 0 ? length - 1 : row - 1;
      digest = (31 * digest + data[prevIdx] + i % 17) % 16777213;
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
