import {
  NETSIZE,
  initNet,
  inxsearch,
  learn,
  paletteRgbBuf,
  unbiasAndBuildIndex
} from "./neuquant";

const IMG_W: i32 = 128;
const IMG_H: i32 = 96;
const IMG_PIX: i32 = IMG_W * IMG_H;
const IMG_RGB_BYTES: i32 = IMG_PIX * 3;

const srcRgbBuf: usize = memory.data(IMG_RGB_BYTES);
const dstIdxBuf: usize = memory.data(IMG_PIX);

@inline
function fnv64U64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function hashBytes(h0: u64, ptr: usize, len: i32): u64 {
  let h = h0;
  for (let i: i32 = 0; i < len; i++) {
    h = (h ^ (load<u8>(ptr + (i as usize)) as u64)) * 1099511628211;
  }
  return h;
}

@inline
function clampU8(v: i32): u8 {
  if (v < 0) return 0;
  if (v > 255) return 255;
  return v as u8;
}

function buildTruecolorScene(ptr: usize): void {
  for (let y: i32 = 0; y < IMG_H; y++) {
    for (let x: i32 = 0; x < IMG_W; x++) {
      const off = ptr + (((y * IMG_W + x) * 3) as usize);

      // Rich continuous gradients + chromatic spheres + foliage/sky clusters
      let r = (x * 255) / (IMG_W - 1);
      let g = (y * 230) / (IMG_H - 1);
      let b = 220 - ((x * 160) / IMG_W) + ((y * 80) / IMG_H);

      // Warm coral sphere
      const dx1 = x - 42;
      const dy1 = y - 34;
      const d1 = dx1 * dx1 + dy1 * dy1;
      if (d1 < 529) {
        const shade = 255 - (d1 * 180) / 529;
        r = shade;
        g = (shade * 3) >> 2;
        b = shade >> 2;
      }

      // Emerald-cyan jewel sphere
      const dx2 = x - 90;
      const dy2 = y - 62;
      const d2 = dx2 * dx2 + dy2 * dy2;
      if (d2 < 625) {
        const shade = 255 - (d2 * 190) / 625;
        r = shade >> 3;
        g = shade;
        b = (shade * 4) / 5;
      }

      // Crisp diagonal color spectrum stripe
      if (x + y > 135 && x + y < 155) {
        r = ((x * 5) & 255);
        g = 255 - ((y * 4) & 255);
        b = 180;
      }

      store<u8>(off, clampU8(r));
      store<u8>(off + 1, clampU8(g));
      store<u8>(off + 2, clampU8(b));
    }
  }
}

function quantizeAndScore(sampleFac: i32, h0: u64): u64 {
  initNet();
  learn(srcRgbBuf, IMG_RGB_BYTES, sampleFac);
  unbiasAndBuildIndex();

  let totalL1Err: u64 = 0;
  for (let i: i32 = 0; i < IMG_PIX; i++) {
    const off = srcRgbBuf + ((i * 3) as usize);
    const r = load<u8>(off) as i32;
    const g = load<u8>(off + 1) as i32;
    const b = load<u8>(off + 2) as i32;

    const pidx = inxsearch(r, g, b);
    store<u8>(dstIdxBuf + (i as usize), pidx as u8);

    const poff = paletteRgbBuf + ((pidx * 3) as usize);
    let dr = r - (load<u8>(poff) as i32);
    let dg = g - (load<u8>(poff + 1) as i32);
    let db = b - (load<u8>(poff + 2) as i32);
    if (dr < 0) dr = -dr;
    if (dg < 0) dg = -dg;
    if (db < 0) db = -db;
    totalL1Err += (dr + dg + db) as u64;
  }

  let h = fnv64U64(h0, sampleFac as u64);
  h = fnv64U64(h, totalL1Err);
  h = hashBytes(h, paletteRgbBuf, NETSIZE * 3);
  h = hashBytes(h, dstIdxBuf, IMG_PIX);
  return h;
}

export function benchmark(): u64 {
  buildTruecolorScene(srcRgbBuf);
  let h: u64 = 14695981039346656037;
  h = quantizeAndScore(1, h);
  h = quantizeAndScore(3, h);
  return h;
}
