const PIXELS = 52 * 56;
const terrain = new Int32Array(PIXELS);
const cellLim = new Int32Array(PIXELS);
const cellLab = new Int32Array(PIXELS);

const HEAP_CAP = 32768;
const heapLim = new Int32Array(HEAP_CAP);
const heapLab = new Int32Array(HEAP_CAP);
const heapPix = new Int32Array(HEAP_CAP);
let heapSize = 0;

function heapLess(aLim, aLab, aPix, bLim, bLab, bPix) {
  if (aLim !== bLim) return aLim < bLim;
  if (aLab !== bLab) return aLab < bLab;
  return aPix < bPix;
}

function heapPush(lim, lab, pix) {
  let i = heapSize++;
  while (i > 0) {
    const p = (i - 1) >> 1;
    if (heapLess(lim, lab, pix, heapLim[p], heapLab[p], heapPix[p])) {
      heapLim[i] = heapLim[p];
      heapLab[i] = heapLab[p];
      heapPix[i] = heapPix[p];
      i = p;
    } else {
      break;
    }
  }
  heapLim[i] = lim;
  heapLab[i] = lab;
  heapPix[i] = pix;
}

function heapPop() {
  const n = --heapSize;
  if (n > 0) {
    const lLim = heapLim[n];
    const lLab = heapLab[n];
    const lPix = heapPix[n];
    let i = 0;
    while (true) {
      const left = (i << 1) + 1;
      if (left >= n) break;
      let smallest = left;
      const right = left + 1;
      if (
        right < n &&
        heapLess(heapLim[right], heapLab[right], heapPix[right], heapLim[left], heapLab[left], heapPix[left])
      ) {
        smallest = right;
      }
      if (heapLess(heapLim[smallest], heapLab[smallest], heapPix[smallest], lLim, lLab, lPix)) {
        heapLim[i] = heapLim[smallest];
        heapLab[i] = heapLab[smallest];
        heapPix[i] = heapPix[smallest];
        i = smallest;
      } else {
        break;
      }
    }
    heapLim[i] = lLim;
    heapLab[i] = lLab;
    heapPix[i] = lPix;
  }
}

function __workloadChecksum() {
  let checksum = 17;
  for (let scene = 0; scene < 28; scene++) {
    const ox = 17 + (scene % 19);
    const oy = 19 + (scene % 11);
    for (let y = 0; y < 52; y++) {
      const dy = y - oy;
      const dy2 = dy * dy;
      const rowBase = y * 56;
      for (let x = 0; x < 56; x++) {
        const dx = x - ox;
        terrain[rowBase + x] = (dx * dx + dy2 + 3 * x * y + 13 * x + 17 * y) % 503;
      }
    }
    cellLim.fill(8192);
    cellLab.fill(16);
    heapSize = 0;
    for (let label = 1; label < 9; label++) {
      const seed = (173 * label + 37 * scene) % PIXELS;
      const h = terrain[seed];
      cellLim[seed] = h;
      cellLab[seed] = label;
      heapPush(h, label, seed);
    }
    while (heapSize > 0) {
      const limit = heapLim[0];
      const label = heapLab[0];
      const pixel = heapPix[0];
      heapPop();
      if (cellLim[pixel] !== limit || cellLab[pixel] !== label) {
        continue;
      }
      const y = (pixel / 56) | 0;
      const x = pixel - y * 56;
      if (y > 0) {
        const nb = pixel - 56;
        const edge = terrain[nb] > limit ? terrain[nb] : limit;
        if (edge < cellLim[nb] || (edge === cellLim[nb] && label < cellLab[nb])) {
          cellLim[nb] = edge;
          cellLab[nb] = label;
          heapPush(edge, label, nb);
        }
      }
      if (y < 51) {
        const nb = pixel + 56;
        const edge = terrain[nb] > limit ? terrain[nb] : limit;
        if (edge < cellLim[nb] || (edge === cellLim[nb] && label < cellLab[nb])) {
          cellLim[nb] = edge;
          cellLab[nb] = label;
          heapPush(edge, label, nb);
        }
      }
      if (x > 0) {
        const nb = pixel - 1;
        const edge = terrain[nb] > limit ? terrain[nb] : limit;
        if (edge < cellLim[nb] || (edge === cellLim[nb] && label < cellLab[nb])) {
          cellLim[nb] = edge;
          cellLab[nb] = label;
          heapPush(edge, label, nb);
        }
      }
      if (x < 55) {
        const nb = pixel + 1;
        const edge = terrain[nb] > limit ? terrain[nb] : limit;
        if (edge < cellLim[nb] || (edge === cellLim[nb] && label < cellLab[nb])) {
          cellLim[nb] = edge;
          cellLab[nb] = label;
          heapPush(edge, label, nb);
        }
      }
    }
    let boundaries = 0;
    for (let pixel = 0; pixel < PIXELS; pixel++) {
      const region = cellLab[pixel];
      const height = cellLim[pixel];
      if (pixel % 56 !== 55 && region !== cellLab[pixel + 1]) {
        boundaries++;
      }
      if (pixel + 56 < PIXELS && region !== cellLab[pixel + 56]) {
        boundaries++;
      }
      checksum = (31 * checksum + 71 * region + height) % 16777213;
    }
    checksum = (31 * checksum + boundaries + scene) % 16777213;
  }
  return checksum >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
