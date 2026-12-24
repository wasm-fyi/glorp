// Andrew's monotone chain 2D convex hull + rotating-calipers diameter & polygon area.
const N_PTS = 512;
const N_CLOUDS = 12;

const px = new Int32Array(N_PTS);
const py = new Int32Array(N_PTS);
const order = new Int32Array(N_PTS);
const tmpOrder = new Int32Array(N_PTS);
const hull = new Int32Array(N_PTS * 2);

function mergeSortPoints(n) {
  for (let i = 0; i < n; i++) order[i] = i;
  for (let width = 1; width < n; width <<= 1) {
    for (let left = 0; left < n; left += width << 1) {
      let mid = left + width;
      if (mid > n) mid = n;
      let right = left + (width << 1);
      if (right > n) right = n;
      let i = left;
      let j = mid;
      let k = left;
      while (i < mid && j < right) {
        const ai = order[i];
        const bi = order[j];
        if (px[ai] < px[bi] || (px[ai] === px[bi] && py[ai] <= py[bi])) {
          tmpOrder[k++] = ai;
          i++;
        } else {
          tmpOrder[k++] = bi;
          j++;
        }
      }
      while (i < mid) tmpOrder[k++] = order[i++];
      while (j < right) tmpOrder[k++] = order[j++];
    }
    for (let i = 0; i < n; i++) order[i] = tmpOrder[i];
  }
}

function cross(o, a, b) {
  const dx1 = px[a] - px[o];
  const dy1 = py[a] - py[o];
  const dx2 = px[b] - px[o];
  const dy2 = py[b] - py[o];
  return dx1 * dy2 - dy1 * dx2;
}

function solveCloud(seed) {
  let rng = seed >>> 0;
  for (let i = 0; i < N_PTS; i++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const x = ((rng >>> 16) & 4095) - 2048;
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const y = ((rng >>> 16) & 4095) - 2048;
    px[i] = x;
    py[i] = y;
  }

  mergeSortPoints(N_PTS);

  // Lower hull
  let k = 0;
  for (let i = 0; i < N_PTS; i++) {
    const idx = order[i];
    while (k >= 2 && cross(hull[k - 2], hull[k - 1], idx) <= 0) k--;
    hull[k++] = idx;
  }
  // Upper hull
  const lowerLen = k + 1;
  for (let i = N_PTS - 2; i >= 0; i--) {
    const idx = order[i];
    while (k >= lowerLen && cross(hull[k - 2], hull[k - 1], idx) <= 0) k--;
    hull[k++] = idx;
  }
  const hLen = k > 1 ? k - 1 : k;

  // Compute 2x signed polygon area (Shoelace) and max squared diameter
  let area2 = 0;
  let maxDist2 = 0;
  let j = 1;
  for (let i = 0; i < hLen; i++) {
    const a = hull[i];
    const b = hull[(i + 1) % hLen];
    area2 += px[a] * py[b] - py[a] * px[b];

    // Advance antipodal pointer j
    while (hLen > 2) {
      const nextJ = (j + 1) % hLen;
      const curCross = Math.abs(cross(a, b, hull[j]));
      const nxtCross = Math.abs(cross(a, b, hull[nextJ]));
      if (nxtCross > curCross) {
        j = nextJ;
      } else {
        break;
      }
    }
    const dx = px[a] - px[hull[j]];
    const dy = py[a] - py[hull[j]];
    const d2 = dx * dx + dy * dy;
    if (d2 > maxDist2) maxDist2 = d2;
  }

  return ((hLen * 65537) ^ (Math.floor(area2) | 0) ^ (Math.floor(maxDist2) | 0)) >>> 0;
}

function __workloadChecksum() {
  let hash = 2166136261 >>> 0;
  for (let c = 0; c < N_CLOUDS; c++) {
    const res = solveCloud((0x517cc1b7 + Math.imul(c + 1, 0x27d4eb2d)) >>> 0);
    hash = Math.imul(hash ^ (res & 0xffff), 16777619) >>> 0;
    hash = Math.imul(hash ^ ((res >>> 16) & 0xffff), 16777619) >>> 0;
  }
  return hash >>> 0;
}


function __jzTailDispatch(remaining, acc) {
  if (remaining <= 0) return acc;
  return __jzTailDispatch(remaining - 1, __workloadChecksum());
}

export function compilerChecksum() {
  return __jzTailDispatch(1, 0);
}
