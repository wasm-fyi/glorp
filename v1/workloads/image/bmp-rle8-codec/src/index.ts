import {
  encodeBmpRle8,
  decodeBmpRle8,
  encodeBmpDibRgb,
  decodeBmpDibRgb,
} from "./bmp";

const W: i32 = 65; // Non-multiple of 4 width to test 4-byte scanline padding
const H: i32 = 64;
const PIXELS_I32: i32 = W * H;
const PIXELS: usize = <usize>PIXELS_I32;

// Static zero-allocation buffers
const PALETTE_PTR = memory.data(1024);
const SRC_IDX_PTR = memory.data(PIXELS_I32);
const DEC_IDX_PTR = memory.data(PIXELS_I32);
const DEC_PAL_PTR = memory.data(1024);
const RLE_BMP_PTR = memory.data(32768);

const SRC_RGBA_PTR = memory.data(PIXELS_I32 * 4);
const DEC_RGBA_PTR = memory.data(PIXELS_I32 * 4);
const DIB_BMP_PTR = memory.data(32768);

function fnv64Bytes(h: u64, ptr: usize, len: usize): u64 {
  for (let i: usize = 0; i < len; i++) {
    h ^= <u64>load<u8>(ptr + i);
    h *= 1099511628211;
  }
  return h;
}

function initTestPalette(): void {
  for (let i: i32 = 0; i < 256; i++) {
    const off: usize = <usize>(i * 4);
    store<u8>(PALETTE_PTR + off + 0, <u8>((i * 5 + 17) & 0xff)); // B
    store<u8>(PALETTE_PTR + off + 1, <u8>((i * 3 + 71) & 0xff)); // G
    store<u8>(PALETTE_PTR + off + 2, <u8>((i * 7 + 29) & 0xff)); // R
    store<u8>(PALETTE_PTR + off + 3, 0);
  }
}

function buildSpritePattern(): void {
  for (let y: i32 = 0; y < H; y++) {
    for (let x: i32 = 0; x < W; x++) {
      let idx: u8 = 0;
      const dx = x - 32;
      const dy = y - 32;
      const r2 = dx * dx + dy * dy;

      if (r2 <= 22 * 22 && r2 >= 10 * 10) {
        // Repeating flat color bands -> RLE8 encoded runs
        idx = <u8>(1 + ((y >> 2) & 15));
      } else if (x >= 10 && x < 24 && y >= 10 && y < 24) {
        // High-frequency gradient -> RLE8 absolute runs
        idx = <u8>(32 + ((x * 7 + y * 13) & 127));
      } else if (y == 50 && x >= 8 && x < 58) {
        // Sparse line with background gaps -> RLE8 delta escapes
        idx = ((x / 10) & 1) == 0 ? <u8>200 : <u8>0;
      }

      store<u8>(SRC_IDX_PTR + <usize>(y * W + x), idx);

      // Expand palette into RGBA source for 24/32-bit DIB tests
      const palOff: usize = <usize>(idx) * 4;
      const rgbaOff: usize = <usize>(y * W + x) * 4;
      store<u8>(SRC_RGBA_PTR + rgbaOff + 0, load<u8>(PALETTE_PTR + palOff + 2));
      store<u8>(SRC_RGBA_PTR + rgbaOff + 1, load<u8>(PALETTE_PTR + palOff + 1));
      store<u8>(SRC_RGBA_PTR + rgbaOff + 2, load<u8>(PALETTE_PTR + palOff + 0));
      store<u8>(SRC_RGBA_PTR + rgbaOff + 3, idx == 0 ? 0 : 255);
    }
  }
}

export function benchmark(): u64 {
  initTestPalette();
  buildSpritePattern();

  let h: u64 = 14695981039346656037;

  // 1. 8-bit BI_RLE8 encode + decode round-trip
  const rleSize = encodeBmpRle8(SRC_IDX_PTR, PALETTE_PTR, W, H, RLE_BMP_PTR);
  const rcRle = decodeBmpRle8(RLE_BMP_PTR, rleSize, DEC_IDX_PTR, DEC_PAL_PTR, W, H);
  h = fnv64Bytes(h ^ <u64>rleSize ^ <u64>rcRle, RLE_BMP_PTR, <usize>rleSize);

  let rleMismatch: u64 = 0;
  for (let i: usize = 0; i < PIXELS; i++) {
    if (load<u8>(SRC_IDX_PTR + i) != load<u8>(DEC_IDX_PTR + i)) {
      rleMismatch++;
    }
  }
  h ^= rleMismatch << 40;
  h = fnv64Bytes(h, DEC_IDX_PTR, PIXELS);

  // 2. 24-bit BI_RGB DIB encode + decode (tests 4-byte scanline padding on width=65)
  const bmp24Size = encodeBmpDibRgb(SRC_RGBA_PTR, W, H, 24, DIB_BMP_PTR);
  const rc24 = decodeBmpDibRgb(DIB_BMP_PTR, DEC_RGBA_PTR, W, H, 24);
  h = fnv64Bytes(h ^ <u64>bmp24Size ^ <u64>rc24, DIB_BMP_PTR, <usize>bmp24Size);

  let rgb24Mismatch: u64 = 0;
  for (let i: usize = 0; i < PIXELS; i++) {
    const off = i * 4;
    if (
      load<u8>(SRC_RGBA_PTR + off + 0) != load<u8>(DEC_RGBA_PTR + off + 0) ||
      load<u8>(SRC_RGBA_PTR + off + 1) != load<u8>(DEC_RGBA_PTR + off + 1) ||
      load<u8>(SRC_RGBA_PTR + off + 2) != load<u8>(DEC_RGBA_PTR + off + 2)
    ) {
      rgb24Mismatch++;
    }
  }
  h ^= rgb24Mismatch << 48;

  // 3. 32-bit BI_RGB DIB encode + decode
  const bmp32Size = encodeBmpDibRgb(SRC_RGBA_PTR, W, H, 32, DIB_BMP_PTR);
  const rc32 = decodeBmpDibRgb(DIB_BMP_PTR, DEC_RGBA_PTR, W, H, 32);
  h = fnv64Bytes(h ^ <u64>bmp32Size ^ <u64>rc32, DEC_RGBA_PTR, PIXELS * 4);

  return h;
}
