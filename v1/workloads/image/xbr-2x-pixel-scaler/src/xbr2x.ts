export const MAX_W: i32 = 64;
export const MAX_H: i32 = 64;

export const SRC_PTR: usize = memory.data(MAX_W * MAX_H * 4);
export const DST_PTR: usize = memory.data((MAX_W * 2) * (MAX_H * 2) * 4);

const YUV_THRESHOLD: i32 = 12000;

@inline
function iabs(x: i32): i32 {
  return x < 0 ? -x : x;
}

@inline
function df(a: u32, b: u32): i32 {
  if (a == b) return 0;
  const r1: i32 = <i32>((a >>> 16) & 0xff);
  const g1: i32 = <i32>((a >>> 8) & 0xff);
  const b1: i32 = <i32>(a & 0xff);

  const r2: i32 = <i32>((b >>> 16) & 0xff);
  const g2: i32 = <i32>((b >>> 8) & 0xff);
  const b2: i32 = <i32>(b & 0xff);

  const dr = r1 - r2;
  const dg = g1 - g2;
  const db = b1 - b2;

  const dy = iabs(299 * dr + 587 * dg + 114 * db);
  const du = iabs(-169 * dr - 331 * dg + 500 * db);
  const dv = iabs(500 * dr - 419 * dg - 81 * db);

  return ((dy * 48) >> 8) + ((du * 7) >> 8) + ((dv * 6) >> 8);
}

@inline
function eq(a: u32, b: u32): bool {
  return df(a, b) < 155;
}

@inline
function blendWeight(dst: u32, src: u32, wDst: u32, wSrc: u32, shift: i32): u32 {
  const rb = (((dst & 0x00ff00ff) * wDst + (src & 0x00ff00ff) * wSrc) >>> shift) & 0x00ff00ff;
  const g = (((dst & 0x0000ff00) * wDst + (src & 0x0000ff00) * wSrc) >>> shift) & 0x0000ff00;
  return 0xff000000 | rb | g;
}

@inline
function alphaBlend32W(dst: u32, src: u32): u32 {
  return blendWeight(dst, src, 7, 1, 3);
}

@inline
function alphaBlend64W(dst: u32, src: u32): u32 {
  return blendWeight(dst, src, 3, 1, 2);
}

@inline
function alphaBlend128W(dst: u32, src: u32): u32 {
  return blendWeight(dst, src, 1, 1, 1);
}

@inline
function alphaBlend192W(dst: u32, src: u32): u32 {
  return blendWeight(dst, src, 1, 3, 2);
}

@inline
function alphaBlend224W(dst: u32, src: u32): u32 {
  return blendWeight(dst, src, 1, 7, 3);
}

@inline
function loadSrc(x: i32, y: i32, w: i32, h: i32): u32 {
  const cx = x < 0 ? 0 : (x >= w ? w - 1 : x);
  const cy = y < 0 ? 0 : (y >= h ? h - 1 : y);
  return load<u32>(SRC_PTR + <usize>((cy * w + cx) << 2));
}

// Corner state returned via module globals to stay strictly zero-allocation & Wasm 1.0 MVP (no multi-value)
let outE0: u32 = 0;
let outE1: u32 = 0;
let outE2: u32 = 0;
let outE3: u32 = 0;
let edgeCount: u32 = 0;

function filt2(
  pe: u32,
  pi: u32,
  ph: u32,
  pf: u32,
  pg: u32,
  pc: u32,
  pd: u32,
  pb: u32,
  f4: u32,
  i4: u32,
  h5: u32,
  i5: u32,
  corner: i32
): void {
  if (pe == ph || pe == pf) return;

  const e = df(pe, pc) + df(pe, pg) + df(pi, h5) + df(pi, f4) + 4 * df(ph, pf);
  const i = df(ph, pd) + df(ph, i5) + df(pf, i4) + df(pf, pb) + 4 * df(pe, pi);

  if (e >= i) return;

  const ex = (pe != ph && pe != pf);
  if (!ex) return;

  const edr = (e < i) &&
    ((!eq(pf, pb) && !eq(ph, pd)) ||
      (eq(pe, pi) && (!eq(pf, i4) && !eq(ph, i5))) ||
      eq(pe, pg) ||
      eq(pe, pc));

  if (!edr) return;

  edgeCount++;
  const px = df(pe, pf) <= df(pe, ph) ? pf : ph;
  const df_fg = df(pf, pg);
  const df_hc = df(ph, pc);
  const edr_left = (df_fg * 2 <= df_hc) && pg != pd && pc != pb;
  const edr_up = (df_hc * 2 <= df_fg) && pc != pb && pg != pd;

  if (corner == 3) {
    if (edr_left && edr_up) {
      outE3 = alphaBlend224W(outE3, px);
      outE2 = alphaBlend64W(outE2, px);
      outE1 = outE2;
    } else if (edr_left) {
      outE3 = alphaBlend192W(outE3, px);
      outE2 = alphaBlend64W(outE2, px);
    } else if (edr_up) {
      outE3 = alphaBlend192W(outE3, px);
      outE1 = alphaBlend64W(outE1, px);
    } else {
      outE3 = alphaBlend128W(outE3, px);
    }
    if (df(pe, px) < YUV_THRESHOLD && edr_left && edr_up) {
      outE3 = alphaBlend32W(outE3, px);
    }
  } else if (corner == 1) {
    if (edr_left && edr_up) {
      outE1 = alphaBlend224W(outE1, px);
      outE3 = alphaBlend64W(outE3, px);
      outE0 = outE3;
    } else if (edr_left) {
      outE1 = alphaBlend192W(outE1, px);
      outE3 = alphaBlend64W(outE3, px);
    } else if (edr_up) {
      outE1 = alphaBlend192W(outE1, px);
      outE0 = alphaBlend64W(outE0, px);
    } else {
      outE1 = alphaBlend128W(outE1, px);
    }
  } else if (corner == 0) {
    if (edr_left && edr_up) {
      outE0 = alphaBlend224W(outE0, px);
      outE1 = alphaBlend64W(outE1, px);
      outE2 = outE1;
    } else if (edr_left) {
      outE0 = alphaBlend192W(outE0, px);
      outE1 = alphaBlend64W(outE1, px);
    } else if (edr_up) {
      outE0 = alphaBlend192W(outE0, px);
      outE2 = alphaBlend64W(outE2, px);
    } else {
      outE0 = alphaBlend128W(outE0, px);
    }
  } else {
    if (edr_left && edr_up) {
      outE2 = alphaBlend224W(outE2, px);
      outE0 = alphaBlend64W(outE0, px);
      outE3 = outE0;
    } else if (edr_left) {
      outE2 = alphaBlend192W(outE2, px);
      outE0 = alphaBlend64W(outE0, px);
    } else if (edr_up) {
      outE2 = alphaBlend192W(outE2, px);
      outE3 = alphaBlend64W(outE3, px);
    } else {
      outE2 = alphaBlend128W(outE2, px);
    }
  }
}

export function scaleXbr2x(w: i32, h: i32): u32 {
  edgeCount = 0;
  const dw = w * 2;

  for (let y: i32 = 0; y < h; y++) {
    for (let x: i32 = 0; x < w; x++) {
      // 5x5 neighborhood around E=(x,y):
      //    A1 B1 C1
      // A0  A  B  C C4
      // D0  D  E  F F4
      // G0  G  H  I I4
      //    G5 H5 I5
      const a1 = loadSrc(x - 1, y - 2, w, h);
      const b1 = loadSrc(x, y - 2, w, h);
      const c1 = loadSrc(x + 1, y - 2, w, h);

      const a0 = loadSrc(x - 2, y - 1, w, h);
      const a = loadSrc(x - 1, y - 1, w, h);
      const b = loadSrc(x, y - 1, w, h);
      const c = loadSrc(x + 1, y - 1, w, h);
      const c4 = loadSrc(x + 2, y - 1, w, h);

      const d0 = loadSrc(x - 2, y, w, h);
      const d = loadSrc(x - 1, y, w, h);
      const e = loadSrc(x, y, w, h);
      const f = loadSrc(x + 1, y, w, h);
      const f4 = loadSrc(x + 2, y, w, h);

      const g0 = loadSrc(x - 2, y + 1, w, h);
      const g = loadSrc(x - 1, y + 1, w, h);
      const h0 = loadSrc(x, y + 1, w, h);
      const i = loadSrc(x + 1, y + 1, w, h);
      const i4 = loadSrc(x + 2, y + 1, w, h);

      const g5 = loadSrc(x - 1, y + 2, w, h);
      const h5 = loadSrc(x, y + 2, w, h);
      const i5 = loadSrc(x + 1, y + 2, w, h);

      outE0 = e;
      outE1 = e;
      outE2 = e;
      outE3 = e;

      // 4 rotated orientations around E
      filt2(e, i, h0, f, g, c, d, b, f4, i4, h5, i5, 3); // Bottom-Right
      filt2(e, c, f, b, i, a, h0, d, b1, c1, f4, c4, 1); // Top-Right
      filt2(e, a, b, d, c, g, f, h0, d0, a0, b1, a1, 0); // Top-Left
      filt2(e, g, d, h0, a, i, b, f, h5, g5, d0, g0, 2); // Bottom-Left

      const dx = x * 2;
      const dy = y * 2;
      store<u32>(DST_PTR + <usize>((dy * dw + dx) << 2), outE0);
      store<u32>(DST_PTR + <usize>((dy * dw + dx + 1) << 2), outE1);
      store<u32>(DST_PTR + <usize>(((dy + 1) * dw + dx) << 2), outE2);
      store<u32>(DST_PTR + <usize>(((dy + 1) * dw + dx + 1) << 2), outE3);
    }
  }

  return edgeCount;
}
