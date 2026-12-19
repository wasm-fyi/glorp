// Baseline JPEG 8x8 SIMD FDCT/IDCT + Huffman codec benchmark.
// Encodes and decodes a 128x128 RGB image at Q=75 and Q=50, verifying reconstruction quality.

import "./abort";
import { encodeJpeg, decodeJpeg } from "./jpeg_codec";

const IMG_W: i32 = 128;
const IMG_H: i32 = 128;
const IMG_BYTES: i32 = IMG_W * IMG_H * 3; // 49152 bytes

const SRC_RGB_PTR: usize = memory.data(IMG_BYTES);
const JPEG_BUF_PTR: usize = memory.data(65536);
const DEC_RGB_PTR: usize = memory.data(IMG_BYTES);

@inline
function fnv1aU32(h: u32, v: u32): u32 {
  let x = h;
  x = (x ^ (v & 0xFF)) * 16777619;
  x = (x ^ ((v >> 8) & 0xFF)) * 16777619;
  x = (x ^ ((v >> 16) & 0xFF)) * 16777619;
  x = (x ^ ((v >> 24) & 0xFF)) * 16777619;
  return x;
}

function generateTestImage(): void {
  for (let y: i32 = 0; y < IMG_H; y++) {
    for (let x: i32 = 0; x < IMG_W; x++) {
      let dx = x - 64;
      let dy = y - 64;
      let distSq = dx * dx + dy * dy;
      let checker = (((x >> 3) + (y >> 3)) & 1) * 42;
      let gradR = (x * 2) & 255;
      let gradG = (y * 2) & 255;
      let ring = distSq < 900 ? 64 : (distSq < 2500 ? 28 : 0);

      let r = gradR + ring + (checker >> 1);
      let g = gradG + ((x ^ y) & 63) + (ring >> 1);
      let b = ((255 - gradR + gradG) >> 1) + checker;

      if (r > 255) r = 255;
      if (g > 255) g = 255;
      if (b > 255) b = 255;

      let p = SRC_RGB_PTR + <usize>((y * IMG_W + x) * 3);
      store<u8>(p + 0, <u8>r);
      store<u8>(p + 1, <u8>g);
      store<u8>(p + 2, <u8>b);
    }
  }
}

export function benchmark(): u32 {
  generateTestImage();

  let hash: u32 = 2166136261;
  let qualities = memory.data<i32>([75, 50]);

  for (let qIdx: usize = 0; qIdx < 2; qIdx++) {
    let q = load<i32>(qualities + (qIdx << 2));
    let jpegLen = encodeJpeg(SRC_RGB_PTR, IMG_W, IMG_H, q, JPEG_BUF_PTR);
    let decBytes = decodeJpeg(JPEG_BUF_PTR, jpegLen, DEC_RGB_PTR);
    if (decBytes != <i32>IMG_BYTES) {
      unreachable();
    }

    let sad: u64 = 0;
    for (let i: i32 = 0; i < IMG_BYTES; i++) {
      let a = <i32>load<u8>(SRC_RGB_PTR + <usize>i);
      let b = <i32>load<u8>(DEC_RGB_PTR + <usize>i);
      let d = a - b;
      sad += <u64>(d < 0 ? -d : d);
    }
    // Verify high-fidelity JPEG roundtrip (mean absolute error < 6.0 per channel)
    if (sad > <u64>IMG_BYTES * 6) {
      unreachable();
    }

    hash = fnv1aU32(hash, <u32>jpegLen);
    hash = fnv1aU32(hash, <u32>sad);
    for (let i: i32 = 0; i < jpegLen; i++) {
      hash = (hash ^ <u32>load<u8>(JPEG_BUF_PTR + <usize>i)) * 16777619;
    }
    for (let i: i32 = 0; i < IMG_BYTES; i += 4) {
      hash = fnv1aU32(hash, load<u32>(DEC_RGB_PTR + <usize>i));
    }
  }

  return hash;
}
