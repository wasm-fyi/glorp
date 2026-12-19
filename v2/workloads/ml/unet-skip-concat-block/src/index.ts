import "./abort";
import {
  BUF_A,
  GRID_H,
  GRID_W,
  IN_C,
  initUNetWeights,
  INPUT_PTR,
  runUNetForward,
  SKIP0_PTR,
  SKIP1_PTR,
} from "./unet";

@inline
function fnv1a64(h: u64, val: u64): u64 {
  let x = h ^ val;
  x *= 1099511628211;
  return x;
}

function synthesizeInputGrid(step: i32): void {
  const hw = GRID_H * GRID_W;
  const phase: f32 = <f32>step * 0.45;
  for (let c: i32 = 0; c < IN_C; c++) {
    for (let y: i32 = 0; y < GRID_H; y++) {
      const fy: f32 = <f32>y / <f32>GRID_H;
      for (let x: i32 = 0; x < GRID_W; x++) {
        const fx: f32 = <f32>x / <f32>GRID_W;
        const val: f32 =
          0.6 * Mathf.sin(fx * 9.42 + phase + <f32>c * 0.8) +
          0.4 * Mathf.cos(fy * 12.56 - <f32>c * 0.5) +
          0.2 * (fx - fy);
        store<f32>(INPUT_PTR + (<usize>(c * hw + y * GRID_W + x) << 2), val);
      }
    }
  }
}

function hashQuantizedSimd(hIn: u64, ptr: usize, elems: i32, scale: f32): u64 {
  let h = hIn;
  const vScale = f32x4.splat(scale);
  const vMin = f32x4.splat(-1000000.0);
  const vMax = f32x4.splat(1000000.0);

  for (let i: i32 = 0; i < elems; i += 4) {
    const v = v128.load(ptr + (<usize>i << 2));
    const q = i32x4.trunc_sat_f32x4_s(f32x4.min(f32x4.max(f32x4.mul(v, vScale), vMin), vMax));
    const lo: u64 = <u64>(<u32>i32x4.extract_lane(q, 0)) | (<u64>(<u32>i32x4.extract_lane(q, 1)) << 32);
    const hi: u64 = <u64>(<u32>i32x4.extract_lane(q, 2)) | (<u64>(<u32>i32x4.extract_lane(q, 3)) << 32);
    h = fnv1a64(h, lo);
    h = fnv1a64(h, hi);
  }
  return h;
}

export function benchmark(): u64 {
  initUNetWeights(0x554E_4554_2026_0001);

  let h: u64 = 14695981039346656037;
  for (let step: i32 = 0; step < 2; step++) {
    synthesizeInputGrid(step);
    runUNetForward();
    h = hashQuantizedSimd(h, SKIP0_PTR, 16 * 32 * 32, 1024.0);
    h = hashQuantizedSimd(h, SKIP1_PTR, 32 * 16 * 16, 1024.0);
    h = hashQuantizedSimd(h, BUF_A, 4 * 32 * 32, 4096.0);
  }
  return h;
}
