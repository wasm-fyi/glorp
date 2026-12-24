const MOD = 16777213;
const values = new Int32Array(49);
const slopes = new Int32Array(1035);
const offsets = new Int32Array(49);

function shellSort(arr, n) {
  let gap = 1;
  while (gap < n) {
    gap = gap * 3 + 1;
  }
  while (gap > 1) {
    gap = (gap / 3) | 0;
    for (let i = gap; i < n; i++) {
      const tmp = arr[i];
      let j = i;
      while (j >= gap && arr[j - gap] > tmp) {
        arr[j] = arr[j - gap];
        j -= gap;
      }
      arr[j] = tmp;
    }
  }
}

function __workloadChecksum() {
  let digest = 17;
  for (let unit = 0; unit < 119; unit++) {
    const base = 71 + ((unit + 9) % 44) - 11;
    const rate = 9 + (unit % 53);
    const spike = 91 + (unit % 17);
    for (let x = 0; x < 49; x++) {
      let v = base + (((x * rate) / 8) | 0) + ((x * 31 + unit * 19) % 23);
      if ((x * 7 + unit) % 41 < 6) {
        v += spike;
      }
      values[x] = v;
    }
    let count = 0;
    for (let i = 0; i < 49; i++) {
      const vi = values[i];
      for (let j = i + 4; j < 49; j++) {
        let s = ((8 * (values[j] - vi)) / (j - i)) | 0;
        if (s > 200) s = 200;
        if (s < -200) s = -200;
        slopes[count] = s;
        count++;
      }
    }
    shellSort(slopes, count);
    const slope = slopes[(count - 1) >> 1];
    for (let x = 0; x < 49; x++) {
      offsets[x] = values[x] - (((slope * x) / 8) | 0);
    }
    shellSort(offsets, 49);
    const offset = offsets[24];
    let residual = 0;
    for (let x = 0; x < 49; x++) {
      let d = offsets[x] - offset;
      if (d < 0) d = -d;
      residual += d;
    }
    digest = (digest * 31 + 11 * (slope + 200) + 17 * (offset + 1000) + residual) % MOD;
    if (digest < 0) digest += MOD;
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
