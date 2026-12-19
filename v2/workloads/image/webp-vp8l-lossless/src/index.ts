import "./abort";
import { BITSTREAM_BUF } from "./bitstream";
import { DEC_PIXELS, decodeVP8L } from "./decoder";
import { encodeVP8LPaletteSprite, encodeVP8LPhoto, SRC_PIXELS } from "./encoder";
import { verifyBuffersEqualSIMD } from "./transforms";

const PALETTE_16: usize = memory.data(16 * 4);

@inline
function fnv1a64(h: u64, v: u64): u64 {
  let x = h;
  let w = v;
  for (let i = 0; i < 8; i++) {
    x = (x ^ (w & 0xff)) * 1099511628211;
    w >>= 8;
  }
  return x;
}

function synthesizePhotoImage(w: i32, h: i32): void {
  let rng: u32 = 0x517cc1b7;
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      let r: u32 = ((x * 255) / w) & 0xff;
      let g: u32 = ((y * 255) / h) & 0xff;
      let b: u32 = (((x + y) * 180) / (w + h)) & 0xff;
      let a: u32 = 255;

      // Repeated UI icon / tile blocks to exercise LZ77 + Color Cache
      if (x >= 16 && x < 80 && y >= 16 && y < 48) {
        const lx = x & 15;
        const ly = y & 15;
        if (lx >= 3 && lx <= 12 && ly >= 3 && ly <= 12) {
          r = 240 - <u32>(lx * 10);
          g = 110 + <u32>(ly * 8);
          b = 60 + <u32>((lx ^ ly) * 7);
          a = 220;
        }
      } else if ((x ^ y) % 19 == 0) {
        // Subtle texture noise
        r = (r + (rng & 15)) & 0xff;
        g = (g + ((rng >> 4) & 15)) & 0xff;
      }

      const argb: u32 = (a << 24) | (r << 16) | (g << 8) | b;
      store<u32>(SRC_PIXELS + <usize>((y * w + x) * 4), argb);
    }
  }
}

function synthesizeSpriteSheet(w: i32, h: i32): void {
  // Build 16-color retro palette
  for (let i = 0; i < 16; i++) {
    const r: u32 = <u32>((i * 53 + 20) & 0xff);
    const g: u32 = <u32>((i * 97 + 40) & 0xff);
    const b: u32 = <u32>((i * 151 + 10) & 0xff);
    const a: u32 = i == 0 ? 0 : 255;
    store<u32>(PALETTE_16 + <usize>(i * 4), (a << 24) | (r << 16) | (g << 8) | b);
  }
  for (let y = 0; y < h; y++) {
    for (let x = 0; x < w; x++) {
      const tx = x & 15;
      const ty = y & 15;
      const dx = tx - 8;
      const dy = ty - 8;
      const d2 = dx * dx + dy * dy;
      let pidx = 0;
      if (d2 < 36) {
        pidx = 1 + ((dx + dy + 16 + (x >> 4) + (y >> 4)) % 15);
      } else if ((x & 7) == 0 || (y & 7) == 0) {
        pidx = 14;
      }
      const col = load<u32>(PALETTE_16 + <usize>(pidx * 4));
      store<u32>(SRC_PIXELS + <usize>((y * w + x) * 4), col);
    }
  }
}

export function benchmark(): u64 {
  let hash: u64 = 14695981039346656037;

  // Test 1: 96x64 Photo + UI image (SubtractGreen + CrossColor + Predictor + ColorCache + MetaHuffman + LZ77)
  const w1 = 96;
  const h1 = 64;
  synthesizePhotoImage(w1, h1);
  const bytes1 = encodeVP8LPhoto(w1, h1);
  const res1 = decodeVP8L(BITSTREAM_BUF, bytes1, DEC_PIXELS);
  if (!res1.ok || res1.width != w1 || res1.height != h1) {
    return 0xBAD1000000000001;
  }
  if (verifyBuffersEqualSIMD(SRC_PIXELS, DEC_PIXELS, w1 * h1) != 0) {
    return 0xBAD1000000000002;
  }
  hash = fnv1a64(hash, <u64>bytes1);
  hash = fnv1a64(hash, <u64>res1.lz77Matches);
  hash = fnv1a64(hash, <u64>res1.cacheHits);
  hash = fnv1a64(hash, <u64>res1.literals);
  for (let i = 0; i < w1 * h1; i++) {
    hash = fnv1a64(hash, <u64>load<u32>(DEC_PIXELS + <usize>(i * 4)));
  }

  // Test 2: 64x64 16-color Indexed Sprite Sheet (ColorIndexing 4-bit packing + ColorCache + LZ77)
  const w2 = 64;
  const h2 = 64;
  synthesizeSpriteSheet(w2, h2);
  const bytes2 = encodeVP8LPaletteSprite(w2, h2, 16, PALETTE_16);
  const res2 = decodeVP8L(BITSTREAM_BUF, bytes2, DEC_PIXELS);
  if (!res2.ok || res2.width != w2 || res2.height != h2) {
    return 0xBAD2000000000001;
  }
  if (verifyBuffersEqualSIMD(SRC_PIXELS, DEC_PIXELS, w2 * h2) != 0) {
    return 0xBAD2000000000002;
  }
  hash = fnv1a64(hash, <u64>bytes2);
  hash = fnv1a64(hash, <u64>res2.lz77Matches);
  hash = fnv1a64(hash, <u64>res2.cacheHits);
  for (let i = 0; i < w2 * h2; i++) {
    hash = fnv1a64(hash, <u64>load<u32>(DEC_PIXELS + <usize>(i * 4)));
  }

  return hash;
}
