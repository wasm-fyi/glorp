import {
  MAX_H,
  MAX_W,
  buildIntegralTables,
  otsuThreshold,
  sauvolaThreshold
} from "./thresh";

const IMG_PIX: i32 = MAX_W * MAX_H;

const srcDocBuf: usize = memory.data(IMG_PIX);
const outOtsuBuf: usize = memory.data(IMG_PIX);
const outSauvolaABuf: usize = memory.data(IMG_PIX);
const outSauvolaBBuf: usize = memory.data(IMG_PIX);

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

function xorshift32(s: u32): u32 {
  s ^= s << 13;
  s ^= s >> 17;
  s ^= s << 5;
  return s;
}

function buildDegradedDocument(ptr: usize, seed: u32): void {
  let rng = seed;
  for (let y: i32 = 0; y < MAX_H; y++) {
    for (let x: i32 = 0; x < MAX_W; x++) {
      // Non-uniform illumination: bright top-left, heavy shadow bottom-right
      let bg: i32 = 232 - (x * 75) / MAX_W - (y * 82) / MAX_H;

      // Circular vignette / stain shadow around (120, 88)
      const dx = x - 120;
      const dy = y - 88;
      const d2 = dx * dx + dy * dy;
      if (d2 < 1225) {
        bg -= (48 * (1225 - d2)) / 1225;
      }

      // Simulated document ink: table borders, barcode stripes, and glyph strokes
      let isInk: bool = false;
      if (y === 14 || y === 42 || y === 78 || y === 108) {
        if (x >= 10 && x <= 149) isInk = true;
      }
      if (x === 10 || x === 149) {
        if (y >= 14 && y <= 108) isInk = true;
      }

      // Pseudo-text glyph blocks across rows
      if ((y >= 20 && y <= 36) || (y >= 50 && y <= 70) || (y >= 84 && y <= 102)) {
        if (x >= 16 && x <= 144) {
          const cellX = x % 7;
          const cellY = y % 9;
          const wordHash = ((x / 7) * 31 + (y / 9) * 17) & 15;
          if (cellX >= 1 && cellX <= 5 && cellY >= 1 && cellY <= 6) {
            if (((wordHash + cellX * 3 + cellY * 5) & 3) === 0 || cellX === 1 || cellY === 3) {
              isInk = true;
            }
          }
        }
      }

      // Barcode lines in top-right quadrant
      if (y >= 18 && y <= 38 && x >= 104 && x <= 144) {
        if (((x * 5 + (x >> 1)) & 3) < 2) isInk = true;
      }

      rng = xorshift32(rng);
      const grain = ((rng & 7) as i32) - 3;
      let val = isInk ? (bg - 78 + grain) : (bg + grain);
      if (val < 0) val = 0;
      if (val > 255) val = 255;

      store<u8>(ptr + ((y * MAX_W + x) as usize), val as u8);
    }
  }
}

function countDarkPixels(ptr: usize, len: i32): i32 {
  let c: i32 = 0;
  for (let i: i32 = 0; i < len; i++) {
    if (load<u8>(ptr + (i as usize)) === 0) c++;
  }
  return c;
}

export function benchmark(): u64 {
  buildDegradedDocument(srcDocBuf, 0xA55A1234);

  const otsuT = otsuThreshold(srcDocBuf, outOtsuBuf, MAX_W, MAX_H);
  const otsuFg = countDarkPixels(outOtsuBuf, IMG_PIX);

  buildIntegralTables(srcDocBuf, MAX_W, MAX_H);
  const sauvolaFgA = sauvolaThreshold(srcDocBuf, outSauvolaABuf, MAX_W, MAX_H, 7, 0.22, 128.0);
  const sauvolaFgB = sauvolaThreshold(srcDocBuf, outSauvolaBBuf, MAX_W, MAX_H, 11, 0.30, 128.0);

  let h: u64 = 14695981039346656037;
  h = fnv64U64(h, otsuT as u64);
  h = fnv64U64(h, otsuFg as u64);
  h = fnv64U64(h, sauvolaFgA as u64);
  h = fnv64U64(h, sauvolaFgB as u64);
  h = hashBytes(h, outOtsuBuf, IMG_PIX);
  h = hashBytes(h, outSauvolaABuf, IMG_PIX);
  h = hashBytes(h, outSauvolaBBuf, IMG_PIX);
  return h;
}
