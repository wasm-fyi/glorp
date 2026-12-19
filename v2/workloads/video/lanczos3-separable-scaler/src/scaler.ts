import { PHASES, TAPS } from "./tables";

@inline
function clampI32(v: i32, lo: i32, hi: i32): i32 {
  return v < lo ? lo : (v > hi ? hi : v);
}

// Pass 1: Horizontal 6-tap SIMD128 polyphase Lanczos-3 resampling (srcW x srcH -> dstW x srcH)
export function resampleHorizontalRGBA(
  srcPtr: usize,
  srcW: i32,
  srcH: i32,
  dstPtr: usize,
  dstW: i32,
  bankF32: usize
): void {
  const scaleX: f64 = <f64>srcW / <f64>dstW;
  const maxX = srcW - 1;

  for (let dx: i32 = 0; dx < dstW; dx++) {
    const fx: f64 = (<f64>dx + 0.5) * scaleX - 0.5;
    const ix: i32 = <i32>Math.floor(fx);
    const frac: f64 = fx - <f64>ix;
    let phase: i32 = <i32>(frac * <f64>PHASES + 0.5);
    if (phase >= PHASES) phase = PHASES - 1;

    const cPtr = bankF32 + <usize>(phase * TAPS * 4);
    const w0 = f32x4.splat(load<f32>(cPtr + 0));
    const w1 = f32x4.splat(load<f32>(cPtr + 4));
    const w2 = f32x4.splat(load<f32>(cPtr + 8));
    const w3 = f32x4.splat(load<f32>(cPtr + 12));
    const w4 = f32x4.splat(load<f32>(cPtr + 16));
    const w5 = f32x4.splat(load<f32>(cPtr + 20));

    const x0 = clampI32(ix - 2, 0, maxX);
    const x1 = clampI32(ix - 1, 0, maxX);
    const x2 = clampI32(ix + 0, 0, maxX);
    const x3 = clampI32(ix + 1, 0, maxX);
    const x4 = clampI32(ix + 2, 0, maxX);
    const x5 = clampI32(ix + 3, 0, maxX);

    for (let y: i32 = 0; y < srcH; y++) {
      const rowIn = srcPtr + <usize>(y * srcW * 16);
      let acc = f32x4.mul(v128.load(rowIn + <usize>(x0 * 16)), w0);
      acc = f32x4.add(acc, f32x4.mul(v128.load(rowIn + <usize>(x1 * 16)), w1));
      acc = f32x4.add(acc, f32x4.mul(v128.load(rowIn + <usize>(x2 * 16)), w2));
      acc = f32x4.add(acc, f32x4.mul(v128.load(rowIn + <usize>(x3 * 16)), w3));
      acc = f32x4.add(acc, f32x4.mul(v128.load(rowIn + <usize>(x4 * 16)), w4));
      acc = f32x4.add(acc, f32x4.mul(v128.load(rowIn + <usize>(x5 * 16)), w5));

      const outAddr = dstPtr + <usize>((y * dstW + dx) * 16);
      v128.store(outAddr, acc);
    }
  }
}

// Pass 2: Vertical 6-tap SIMD128 polyphase Lanczos-3 resampling (dstW x srcH -> dstW x dstH)
export function resampleVerticalRGBA(
  midPtr: usize,
  width: i32,
  srcH: i32,
  dstPtr: usize,
  dstH: i32,
  bankF32: usize
): void {
  const scaleY: f64 = <f64>srcH / <f64>dstH;
  const maxY = srcH - 1;
  const vzero = f32x4.splat(0.0);
  const vone = f32x4.splat(1.0);

  for (let dy: i32 = 0; dy < dstH; dy++) {
    const fy: f64 = (<f64>dy + 0.5) * scaleY - 0.5;
    const iy: i32 = <i32>Math.floor(fy);
    const frac: f64 = fy - <f64>iy;
    let phase: i32 = <i32>(frac * <f64>PHASES + 0.5);
    if (phase >= PHASES) phase = PHASES - 1;

    const cPtr = bankF32 + <usize>(phase * TAPS * 4);
    const w0 = f32x4.splat(load<f32>(cPtr + 0));
    const w1 = f32x4.splat(load<f32>(cPtr + 4));
    const w2 = f32x4.splat(load<f32>(cPtr + 8));
    const w3 = f32x4.splat(load<f32>(cPtr + 12));
    const w4 = f32x4.splat(load<f32>(cPtr + 16));
    const w5 = f32x4.splat(load<f32>(cPtr + 20));

    const r0 = midPtr + <usize>(clampI32(iy - 2, 0, maxY) * width * 16);
    const r1 = midPtr + <usize>(clampI32(iy - 1, 0, maxY) * width * 16);
    const r2 = midPtr + <usize>(clampI32(iy + 0, 0, maxY) * width * 16);
    const r3 = midPtr + <usize>(clampI32(iy + 1, 0, maxY) * width * 16);
    const r4 = midPtr + <usize>(clampI32(iy + 2, 0, maxY) * width * 16);
    const r5 = midPtr + <usize>(clampI32(iy + 3, 0, maxY) * width * 16);
    const dstRow = dstPtr + <usize>(dy * width * 16);

    for (let x: i32 = 0; x < width; x++) {
      const off = <usize>(x * 16);
      let acc = f32x4.mul(v128.load(r0 + off), w0);
      acc = f32x4.add(acc, f32x4.mul(v128.load(r1 + off), w1));
      acc = f32x4.add(acc, f32x4.mul(v128.load(r2 + off), w2));
      acc = f32x4.add(acc, f32x4.mul(v128.load(r3 + off), w3));
      acc = f32x4.add(acc, f32x4.mul(v128.load(r4 + off), w4));
      acc = f32x4.add(acc, f32x4.mul(v128.load(r5 + off), w5));
      acc = f32x4.min(f32x4.max(acc, vzero), vone);
      v128.store(dstRow + off, acc);
    }
  }
}

export function quantizeRGBA8(srcPtr: usize, dstBytesPtr: usize, pixelCount: i32): void {
  const v255 = f32x4.splat(255.0);
  const vhalf = f32x4.splat(0.5);
  const vzero = f32x4.splat(0.0);
  for (let i: i32 = 0; i < pixelCount; i++) {
    const px = v128.load(srcPtr + <usize>(i * 16));
    const sc = f32x4.min(f32x4.max(f32x4.add(f32x4.mul(px, v255), vhalf), vzero), v255);
    const qi = i32x4.trunc_sat_f32x4_s(sc);
    const outOff = dstBytesPtr + <usize>(i * 4);
    store<u8>(outOff + 0, <u8>i32x4.extract_lane(qi, 0));
    store<u8>(outOff + 1, <u8>i32x4.extract_lane(qi, 1));
    store<u8>(outOff + 2, <u8>i32x4.extract_lane(qi, 2));
    store<u8>(outOff + 3, 255);
  }
}
