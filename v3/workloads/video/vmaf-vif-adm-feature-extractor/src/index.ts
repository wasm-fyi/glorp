import "./abort";
import { AdmResult, computeAdmFeatures } from "./adm";
import {
  DIS_U8_PTR,
  HEIGHT,
  PIXELS,
  PLANE_A_PTR,
  PLANE_B_PTR,
  PREV_U8_PTR,
  REF_U8_PTR,
  WIDTH,
} from "./constants";
import { buildVifPyramid, computeVifScale } from "./vif";

@external("vmaf_mem", "vmaf_pyr_reset")
declare function vmafPyrReset(): void;

@inline
function mix64(h: u64, x: u64): u64 {
  return (h ^ x) * 1099511628211;
}

/**
 * Synthesizes a sharp natural reference frame with textured terrain, edges, and fine stripes.
 */
function synthesizeRefFrame(dstPtr: usize, frameIdx: i32): void {
  const shift = <f32>frameIdx * <f32>3.5;
  for (let y: i32 = 0; y < HEIGHT; y++) {
    for (let x: i32 = 0; x < WIDTH; x++) {
      const fx = <f32>x + shift;
      const fy = <f32>y - shift * <f32>0.4;
      let v =
        <f32>122.0 +
        <f32>46.0 * Mathf.sin(fx * <f32>0.11 + fy * <f32>0.05) +
        <f32>28.0 * Mathf.cos(fy * <f32>0.17 - fx * <f32>0.04) +
        <f32>18.0 * Mathf.sin((fx - fy) * <f32>0.41);

      // Sharp geometric OSD / edge box
      if (x >= 28 && x < 72 && y >= 22 && y < 60) {
        const checker = ((x >> 2) ^ (y >> 2)) & 1;
        v = checker != 0 ? <f32>210.0 : <f32>52.0;
      }
      let q = <i32>Mathf.round(v);
      if (q < 8) q = 8;
      if (q > 248) q = 248;
      store<u8>(dstPtr + <usize>(y * WIDTH + x), <u8>q);
    }
  }
}

/**
 * Applies streaming compression artifacts:
 *   mode 0: mild quantization (high VMAF ~92)
 *   mode 1: 8x8 macroblock quantization + blocking + low-pass blur (medium VMAF ~68)
 *   mode 2: heavy quantization + ringing + mosquito noise (low VMAF ~42)
 */
function synthesizeDistortedFrame(refPtr: usize, disPtr: usize, mode: i32): void {
  if (mode == 0) {
    for (let i: i32 = 0; i < PIXELS; i++) {
      const r = <i32>load<u8>(refPtr + <usize>i);
      const q = ((r + 3) >> 3) << 3;
      store<u8>(disPtr + <usize>i, <u8>min(255, max(0, q)));
    }
    return;
  }

  // 8x8 block quantization + spatial smoothing + ringing
  const qStep = mode == 1 ? 18 : 34;
  for (let by: i32 = 0; by < HEIGHT; by += 8) {
    for (let bx: i32 = 0; bx < WIDTH; bx += 8) {
      let blockSum: i32 = 0;
      for (let y: i32 = 0; y < 8; y++) {
        for (let x: i32 = 0; x < 8; x++) {
          blockSum += <i32>load<u8>(refPtr + <usize>((by + y) * WIDTH + (bx + x)));
        }
      }
      const dc = blockSum >> 6;
      for (let y: i32 = 0; y < 8; y++) {
        for (let x: i32 = 0; x < 8; x++) {
          const idx = (by + y) * WIDTH + (bx + x);
          const r = <i32>load<u8>(refPtr + <usize>idx);
          const ac = ((r - dc) / qStep) * qStep;
          const blurBlend = mode == 1 ? (dc * 2 + (dc + ac) * 6) >> 3 : (dc * 4 + (dc + ac) * 4) >> 3;
          // Mild ringing near block boundaries
          const ring = (x == 0 || y == 0) && mode == 2 ? ((r & 1) == 0 ? 7 : -7) : 0;
          const v = min(255, max(0, blurBlend + ring));
          store<u8>(disPtr + <usize>idx, <u8>v);
        }
      }
    }
  }
}

function u8ToF32Plane(srcU8: usize, dstF32: usize): void {
  for (let i: i32 = 0; i < PIXELS; i++) {
    store<f32>(dstF32 + <usize>(i << 2), <f32>load<u8>(srcU8 + <usize>i));
  }
}

function computeMotion2(prevPtr: usize, curPtr: usize): f64 {
  let sad: i64 = 0;
  for (let i: i32 = 0; i < PIXELS; i++) {
    sad += <i64>abs(<i32>load<u8>(curPtr + <usize>i) - <i32>load<u8>(prevPtr + <usize>i));
  }
  return <f64>sad / <f64>PIXELS;
}

/**
 * Nonlinear VMAF-like feature fusion into perceptual [0, 100] score.
 */
function aggregateVmafScore(
  vif0: f64,
  vif1: f64,
  vif2: f64,
  vif3: f64,
  adm2: f64,
  motion2: f64
): f64 {
  let score =
    18.0 +
    14.0 * vif0 +
    16.0 * vif1 +
    14.0 * vif2 +
    12.0 * vif3 +
    28.0 * adm2 -
    0.18 * motion2;
  if (score < 0.0) score = 0.0;
  if (score > 100.0) score = 100.0;
  return score;
}

export function benchmark(): u64 {
  vmafPyrReset();
  let h: u64 = 14695981039346656037;
  const admOut = new AdmResult();

  synthesizeRefFrame(PREV_U8_PTR, 0);

  for (let frame: i32 = 1; frame <= 3; frame++) {
    synthesizeRefFrame(REF_U8_PTR, frame);
    const motion2 = computeMotion2(PREV_U8_PTR, REF_U8_PTR);

    for (let mode: i32 = 0; mode < 3; mode++) {
      synthesizeDistortedFrame(REF_U8_PTR, DIS_U8_PTR, mode);

      // Load f32 planes into PLANE_A_PTR (Ref) and PLANE_B_PTR (Dis)
      u8ToF32Plane(REF_U8_PTR, PLANE_A_PTR);
      u8ToF32Plane(DIS_U8_PTR, PLANE_B_PTR);

      // Build 4-scale Gaussian pyramids in $pyr_mem
      buildVifPyramid(0, PLANE_A_PTR);
      buildVifPyramid(1, PLANE_B_PTR);

      const vif0 = computeVifScale(0);
      const vif1 = computeVifScale(1);
      const vif2 = computeVifScale(2);
      const vif3 = computeVifScale(3);

      // Restore base f32 planes for 4-scale DWT ADM2 feature extraction
      u8ToF32Plane(REF_U8_PTR, PLANE_A_PTR);
      u8ToF32Plane(DIS_U8_PTR, PLANE_B_PTR);
      computeAdmFeatures(PLANE_A_PTR, PLANE_B_PTR, WIDTH, HEIGHT, admOut);

      const vmaf = aggregateVmafScore(vif0, vif1, vif2, vif3, admOut.adm2, motion2);

      // Quantize features cleanly to fixed-point units for cross-engine determinism
      h = mix64(h, <u64>Math.round(vif0 * 1000.0));
      h = mix64(h, <u64>Math.round(vif1 * 1000.0));
      h = mix64(h, <u64>Math.round(vif2 * 1000.0));
      h = mix64(h, <u64>Math.round(vif3 * 1000.0));
      h = mix64(h, <u64>Math.round(admOut.adm2 * 1000.0));
      h = mix64(h, <u64>Math.round(admOut.dlm * 1000.0));
      h = mix64(h, <u64>Math.round(admOut.aim * 1000.0));
      h = mix64(h, <u64>Math.round(vmaf * 100.0));
      h = mix64(h, <u64>admOut.tailSubbandL1Sum);
    }

    memory.copy(PREV_U8_PTR, REF_U8_PTR, PIXELS);
  }

  return h;
}
