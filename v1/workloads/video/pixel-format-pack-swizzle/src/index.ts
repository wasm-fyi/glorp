import {
  i420ToRgbaStride,
  rgb565ToRgbaStride,
  rgbaToI420Stride,
  rgbaToRgb565Stride,
  swizzleRgbaBgraStride,
  uyvyToRgbaStride,
} from "./swizzle";

const WIDTH: i32 = 160;
const HEIGHT: i32 = 120;

// Explicit padded scanline strides to exercise stride-aware packing/swizzling
const RGBA_STRIDE: i32 = WIDTH * 4 + 32;
const BGRA_STRIDE: i32 = WIDTH * 4 + 16;
const RGB565_STRIDE: i32 = WIDTH * 2 + 16;
const UYVY_STRIDE: i32 = WIDTH * 2 + 24;
const Y_STRIDE: i32 = WIDTH + 16;
const UV_STRIDE: i32 = (WIDTH >> 1) + 8;

const RGBA_SRC_PTR: usize = memory.data(RGBA_STRIDE * HEIGHT);
const RGBA_TMP_PTR: usize = memory.data(RGBA_STRIDE * HEIGHT);
const BGRA_PTR: usize = memory.data(BGRA_STRIDE * HEIGHT);
const RGB565_A_PTR: usize = memory.data(RGB565_STRIDE * HEIGHT);
const RGB565_B_PTR: usize = memory.data(RGB565_STRIDE * HEIGHT);
const UYVY_PTR: usize = memory.data(UYVY_STRIDE * HEIGHT);
const Y_PTR: usize = memory.data(Y_STRIDE * HEIGHT);
const U_PTR: usize = memory.data(UV_STRIDE * (HEIGHT >> 1));
const V_PTR: usize = memory.data(UV_STRIDE * (HEIGHT >> 1));

@inline
function fnv1a64u32(h: u64, v: u32): u64 {
  for (let s: u32 = 0; s < 32; s += 8) {
    h ^= <u64>((v >> s) & 0xFF);
    h *= 1099511628211;
  }
  return h;
}

function synthesizeFrames(): void {
  for (let y: i32 = 0; y < HEIGHT; y++) {
    const rPtr: usize = RGBA_SRC_PTR + <usize>(y * RGBA_STRIDE);
    const uPtr: usize = UYVY_PTR + <usize>(y * UYVY_STRIDE);
    for (let x: i32 = 0; x < WIDTH; x++) {
      const r: u32 = <u32>((x * 2 + y) & 0xFF);
      const g: u32 = <u32>((x + y * 3) & 0xFF);
      const b: u32 = <u32>(((x ^ y) * 5 + 37) & 0xFF);
      const a: u32 = <u32>(128 + ((x + y) & 0x7F));
      store<u32>(rPtr + <usize>(x * 4), r | (g << 8) | (b << 16) | (a << 24));
    }
    for (let p: i32 = 0; p < (WIDTH >> 1); p++) {
      const y0: u32 = <u32>(24 + ((p * 4 + y * 2) & 0xBF));
      const y1: u32 = <u32>(24 + ((p * 4 + 2 + y * 2) & 0xBF));
      const u: u32 = <u32>(96 + ((p + y) & 0x3F));
      const v: u32 = <u32>(104 + (((p * 3) ^ y) & 0x3F));
      store<u32>(uPtr + <usize>(p * 4), u | (y0 << 8) | (v << 16) | (y1 << 24));
    }
  }
}

function hashPlane32(h: u64, ptr: usize, stride: i32, wordsPerRow: i32, rows: i32): u64 {
  for (let y: i32 = 0; y < rows; y++) {
    const row: usize = ptr + <usize>(y * stride);
    for (let x: i32 = 0; x < wordsPerRow; x++) {
      h = fnv1a64u32(h, load<u32>(row + <usize>(x * 4)));
    }
  }
  return h;
}

function hashPlane8(h: u64, ptr: usize, stride: i32, bytesPerRow: i32, rows: i32): u64 {
  for (let y: i32 = 0; y < rows; y++) {
    const row: usize = ptr + <usize>(y * stride);
    for (let x: i32 = 0; x < bytesPerRow; x++) {
      h ^= <u64>load<u8>(row + <usize>x);
      h *= 1099511628211;
    }
  }
  return h;
}

export function benchmark(): u64 {
  synthesizeFrames();

  // 1. Bit-exact RGBA -> BGRA -> RGBA swizzle roundtrip
  swizzleRgbaBgraStride(RGBA_SRC_PTR, RGBA_STRIDE, BGRA_PTR, BGRA_STRIDE, WIDTH, HEIGHT);
  swizzleRgbaBgraStride(BGRA_PTR, BGRA_STRIDE, RGBA_TMP_PTR, RGBA_STRIDE, WIDTH, HEIGHT);
  for (let y: i32 = 0; y < HEIGHT; y++) {
    const sRow: usize = RGBA_SRC_PTR + <usize>(y * RGBA_STRIDE);
    const tRow: usize = RGBA_TMP_PTR + <usize>(y * RGBA_STRIDE);
    for (let x: i32 = 0; x < WIDTH; x++) {
      if (load<u32>(sRow + <usize>(x * 4)) != load<u32>(tRow + <usize>(x * 4))) {
        unreachable();
      }
    }
  }

  // 2. Idempotent RGB565 quantization roundtrip: RGBA -> RGB565 -> RGBA -> RGB565
  rgbaToRgb565Stride(RGBA_SRC_PTR, RGBA_STRIDE, RGB565_A_PTR, RGB565_STRIDE, WIDTH, HEIGHT);
  rgb565ToRgbaStride(RGB565_A_PTR, RGB565_STRIDE, RGBA_TMP_PTR, RGBA_STRIDE, WIDTH, HEIGHT);
  rgbaToRgb565Stride(RGBA_TMP_PTR, RGBA_STRIDE, RGB565_B_PTR, RGB565_STRIDE, WIDTH, HEIGHT);
  for (let y: i32 = 0; y < HEIGHT; y++) {
    const aRow: usize = RGB565_A_PTR + <usize>(y * RGB565_STRIDE);
    const bRow: usize = RGB565_B_PTR + <usize>(y * RGB565_STRIDE);
    for (let x: i32 = 0; x < WIDTH; x++) {
      if (load<u16>(aRow + <usize>(x * 2)) != load<u16>(bRow + <usize>(x * 2))) {
        unreachable();
      }
    }
  }

  let checksum: u64 = 14695981039346656037;
  checksum = hashPlane32(checksum, BGRA_PTR, BGRA_STRIDE, WIDTH, HEIGHT);
  checksum = hashPlane32(checksum, RGB565_B_PTR, RGB565_STRIDE, WIDTH >> 1, HEIGHT);

  // 3. UYVY 4:2:2 camera -> canonical RGBA -> planar I420 4:2:0 -> RGBA
  uyvyToRgbaStride(UYVY_PTR, UYVY_STRIDE, RGBA_TMP_PTR, RGBA_STRIDE, WIDTH, HEIGHT);
  checksum = hashPlane32(checksum, RGBA_TMP_PTR, RGBA_STRIDE, WIDTH, HEIGHT);

  rgbaToI420Stride(RGBA_TMP_PTR, RGBA_STRIDE, Y_PTR, Y_STRIDE, U_PTR, V_PTR, UV_STRIDE, WIDTH, HEIGHT);
  checksum = hashPlane8(checksum, Y_PTR, Y_STRIDE, WIDTH, HEIGHT);
  checksum = hashPlane8(checksum, U_PTR, UV_STRIDE, WIDTH >> 1, HEIGHT >> 1);
  checksum = hashPlane8(checksum, V_PTR, UV_STRIDE, WIDTH >> 1, HEIGHT >> 1);

  i420ToRgbaStride(Y_PTR, Y_STRIDE, U_PTR, V_PTR, UV_STRIDE, RGBA_TMP_PTR, RGBA_STRIDE, WIDTH, HEIGHT);
  checksum = hashPlane32(checksum, RGBA_TMP_PTR, RGBA_STRIDE, WIDTH, HEIGHT);

  return checksum;
}
