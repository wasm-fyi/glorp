import { BASE_H, BASE_W, loadF32, pyrA_ptr, pyrB_ptr, storeF32 } from "./memory_layout";

function evalSceneIntensity(fx: f32, fy: f32, variant: i32): f32 {
  const cx: f32 = 64.0;
  const cy: f32 = 64.0;
  const dx = fx - cx;
  const dy = fy - cy;
  const r = Mathf.sqrt(dx * dx + dy * dy);

  // Rich multi-frequency texture + crisp corners (squares/diamonds) for Shi-Tomasi
  const wave: f32 =
    <f32>48.0 * Mathf.sin(fx * <f32>0.21 + fy * <f32>0.13 + <f32>variant) +
    <f32>36.0 * Mathf.cos(fx * <f32>0.14 - fy * <f32>0.26) +
    <f32>28.0 * Mathf.sin(r * <f32>0.34);

  // Smoothly antialiased geometric checkerboard blocks
  const gx: f32 = Mathf.sin(fx * <f32>0.392699); // pi / 8
  const gy: f32 = Mathf.sin(fy * <f32>0.392699);
  const checker: f32 = <f32>42.0 * gx * gy;

  // Radial Gaussian blobs
  const b1: f32 = <f32>55.0 * Mathf.exp(-((fx - <f32>38.0) * (fx - <f32>38.0) + (fy - <f32>44.0) * (fy - <f32>44.0)) / <f32>140.0);
  const b2: f32 = <f32>55.0 * Mathf.exp(-((fx - <f32>88.0) * (fx - <f32>88.0) + (fy - <f32>82.0) * (fy - <f32>82.0)) / <f32>160.0);

  let v: f32 = <f32>128.0 + wave + checker + b1 - b2;
  if (v < 0.0) v = 0.0;
  if (v > 255.0) v = 255.0;
  return v;
}

export function trueMotionU(fx: f32, fy: f32, variant: i32): f32 {
  const nx = (fx - 64.0) / 64.0;
  const ny = (fy - 64.0) / 64.0;
  if (variant == 0) {
    return 2.6 - 1.3 * ny + 0.5 * nx;
  }
  return -2.4 + 1.1 * ny + 0.7 * Mathf.cos(nx * 2.0);
}

export function trueMotionV(fx: f32, fy: f32, variant: i32): f32 {
  const nx = (fx - 64.0) / 64.0;
  const ny = (fy - 64.0) / 64.0;
  if (variant == 0) {
    return 1.8 + 1.3 * nx - 0.4 * ny;
  }
  return 2.2 - 1.1 * nx + 0.6 * Mathf.sin(ny * 2.0);
}

export function synthesizeFramePair(variant: i32): void {
  for (let y: i32 = 0; y < BASE_H; y++) {
    const fy = <f32>y;
    for (let x: i32 = 0; x < BASE_W; x++) {
      const fx = <f32>x;
      const idx = y * BASE_W + x;
      storeF32(pyrA_ptr, idx, evalSceneIntensity(fx, fy, variant));

      // Frame B at (x, y) comes from Frame A at (x - u, y - v)
      const u = trueMotionU(fx, fy, variant);
      const v = trueMotionV(fx, fy, variant);
      storeF32(pyrB_ptr, idx, evalSceneIntensity(fx - u, fy - v, variant));
    }
  }
  // Keep loadF32 referenced cleanly
  let _tmp = loadF32(pyrA_ptr, 0);
  if (_tmp < -1.0) storeF32(pyrA_ptr, 0, _tmp);
}
