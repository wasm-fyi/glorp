// Half-space edge-function 2D triangle rasterizer with barycentric color & alpha blending.
const W = 128;
const H = 128;
const N_TRIS = 64;

const fbR = new Uint8Array(W * H);
const fbG = new Uint8Array(W * H);
const fbB = new Uint8Array(W * H);

function edgeFn(ax, ay, bx, by, cx, cy) {
  return (cx - ax) * (by - ay) - (cy - ay) * (bx - ax);
}

function clampByte(v) {
  if (v < 0) return 0;
  if (v > 255) return 255;
  return v | 0;
}

function rasterTriangle(x0, y0, x1, y1, x2, y2, r0, g0, b0, r1, g1, b1, r2, g2, b2, alpha) {
  let area = edgeFn(x0, y0, x1, y1, x2, y2);
  if (area === 0) return;
  if (area < 0) {
    // Flip winding to counter-clockwise
    let t = x1; x1 = x2; x2 = t;
    t = y1; y1 = y2; y2 = t;
    t = r1; r1 = r2; r2 = t;
    t = g1; g1 = g2; g2 = t;
    t = b1; b1 = b2; b2 = t;
    area = -area;
  }

  let minX = x0 < x1 ? x0 : x1;
  if (x2 < minX) minX = x2;
  let maxX = x0 > x1 ? x0 : x1;
  if (x2 > maxX) maxX = x2;
  let minY = y0 < y1 ? y0 : y1;
  if (y2 < minY) minY = y2;
  let maxY = y0 > y1 ? y0 : y1;
  if (y2 > maxY) maxY = y2;

  if (minX < 0) minX = 0;
  if (minY < 0) minY = 0;
  if (maxX >= W) maxX = W - 1;
  if (maxY >= H) maxY = H - 1;

  const invAlpha = 255 - alpha;

  for (let y = minY; y <= maxY; y++) {
    const rowOff = y * W;
    for (let x = minX; x <= maxX; x++) {
      const w0 = edgeFn(x1, y1, x2, y2, x, y);
      if (w0 < 0) continue;
      const w1 = edgeFn(x2, y2, x0, y0, x, y);
      if (w1 < 0) continue;
      const w2 = edgeFn(x0, y0, x1, y1, x, y);
      if (w2 < 0) continue;

      const sr = ((w0 * r0 + w1 * r1 + w2 * r2) / area) | 0;
      const sg = ((w0 * g0 + w1 * g1 + w2 * g2) / area) | 0;
      const sb = ((w0 * b0 + w1 * b1 + w2 * b2) / area) | 0;

      const idx = rowOff + x;
      fbR[idx] = clampByte((sr * alpha + fbR[idx] * invAlpha) >> 8);
      fbG[idx] = clampByte((sg * alpha + fbG[idx] * invAlpha) >> 8);
      fbB[idx] = clampByte((sb * alpha + fbB[idx] * invAlpha) >> 8);
    }
  }
}

function __workloadChecksum() {
  for (let i = 0; i < W * H; i++) {
    fbR[i] = 16;
    fbG[i] = 20;
    fbB[i] = 28;
  }

  let rng = 0x31415927 >>> 0;
  for (let t = 0; t < N_TRIS; t++) {
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const x0 = (rng >>> 25) & 127;
    const y0 = (rng >>> 18) & 127;
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const x1 = (x0 + ((rng >>> 24) & 63) - 32);
    const y1 = (y0 + ((rng >>> 16) & 63) - 32);
    rng = (Math.imul(rng, 1664525) + 1013904223) >>> 0;
    const x2 = (x0 + ((rng >>> 24) & 63) - 32);
    const y2 = (y0 + ((rng >>> 16) & 63) - 32);

    const r0 = (t * 37 + 40) & 255;
    const g0 = (t * 73 + 90) & 255;
    const b0 = (t * 109 + 140) & 255;
    const r1 = (r0 + 95) & 255;
    const g1 = (g0 + 60) & 255;
    const b1 = (b0 + 130) & 255;
    const r2 = (r0 + 170) & 255;
    const g2 = (g0 + 145) & 255;
    const b2 = (b0 + 45) & 255;
    const alpha = 96 + ((t * 19) & 127);

    rasterTriangle(x0, y0, x1, y1, x2, y2, r0, g0, b0, r1, g1, b1, r2, g2, b2, alpha);
  }

  let hash = 2166136261 >>> 0;
  for (let i = 0; i < W * H; i++) {
    hash = Math.imul(hash ^ fbR[i], 16777619) >>> 0;
    hash = Math.imul(hash ^ fbG[i], 16777619) >>> 0;
    hash = Math.imul(hash ^ fbB[i], 16777619) >>> 0;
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
