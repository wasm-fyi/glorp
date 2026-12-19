import { sigmoidf, tanhf, zeroBuffer } from "./math_rng";
import { conv2d3x3 } from "./std_conv";

/// Bilinear interpolation at fractional coordinates (py, px) in a [H, W] plane.
@inline
export function bilinearSample(
  plane: usize,
  h: i32,
  w: i32,
  py: f32,
  px: f32
): f32 {
  if (py <= -1.0 || py >= <f32>h || px <= -1.0 || px >= <f32>w) {
    return 0.0;
  }
  const yLow = <i32>Mathf.floor(py);
  const xLow = <i32>Mathf.floor(px);
  const yHigh = yLow + 1;
  const xHigh = xLow + 1;

  const ly = py - <f32>yLow;
  const lx = px - <f32>xLow;
  const hy: f32 = 1.0 - ly;
  const hx: f32 = 1.0 - lx;

  let v00: f32 = 0.0;
  let v01: f32 = 0.0;
  let v10: f32 = 0.0;
  let v11: f32 = 0.0;

  if (yLow >= 0 && yLow < h) {
    const row = yLow * w;
    if (xLow >= 0 && xLow < w) v00 = load<f32>(plane + <usize>((row + xLow) << 2));
    if (xHigh >= 0 && xHigh < w) v01 = load<f32>(plane + <usize>((row + xHigh) << 2));
  }
  if (yHigh >= 0 && yHigh < h) {
    const row = yHigh * w;
    if (xLow >= 0 && xLow < w) v10 = load<f32>(plane + <usize>((row + xLow) << 2));
    if (xHigh >= 0 && xHigh < w) v11 = load<f32>(plane + <usize>((row + xHigh) << 2));
  }

  return hy * hx * v00 + hy * lx * v01 + ly * hx * v10 + ly * lx * v11;
}

/// Predicts 3*9 = 27 offset/mask channels via 3x3 conv and applies tanh/sigmoid bounding.
/// offsetMaskOut shape: [27, H, W] -> [0..8]: dy, [9..17]: dx, [18..26]: modulation mask m
export function predictOffsetsAndMasks(
  input: usize,
  offWeight: usize,
  offBias: usize,
  offsetMaskOut: usize,
  cIn: i32,
  h: i32,
  w: i32,
  maxOffset: f32
): void {
  conv2d3x3(input, offWeight, offBias, offsetMaskOut, cIn, 27, h, w);
  const hw = h * w;
  for (let k: i32 = 0; k < 18; k++) {
    const base = offsetMaskOut + <usize>(k * hw << 2);
    for (let i: i32 = 0; i < hw; i++) {
      const p = base + <usize>(i << 2);
      store<f32>(p, maxOffset * tanhf(load<f32>(p)));
    }
  }
  for (let k: i32 = 18; k < 27; k++) {
    const base = offsetMaskOut + <usize>(k * hw << 2);
    for (let i: i32 = 0; i < hw; i++) {
      const p = base + <usize>(i << 2);
      store<f32>(p, sigmoidf(load<f32>(p)));
    }
  }
}

/// Modulated Deformable Conv2D 3x3 (DCNv2) forward pass.
/// offsetMask layout: [0..8] dy, [9..17] dx, [18..26] mask m.
export function deformConv2dForward(
  input: usize,
  weight: usize,
  bias: usize,
  offsetMask: usize,
  output: usize,
  sampledBuf: usize,
  cIn: i32,
  cOut: i32,
  h: i32,
  w: i32
): void {
  const hw = h * w;

  // Step 1: Sample deformable receptive field into im2col-style buffer [cIn * 9, H * W]
  for (let ic: i32 = 0; ic < cIn; ic++) {
    const inPlane = input + <usize>(ic * hw << 2);
    for (let ky: i32 = 0; ky < 3; ky++) {
      for (let kx: i32 = 0; kx < 3; kx++) {
        const k = ky * 3 + kx;
        const dyBase = offsetMask + <usize>(k * hw << 2);
        const dxBase = offsetMask + <usize>((9 + k) * hw << 2);
        const mBase = offsetMask + <usize>((18 + k) * hw << 2);
        const dstBase = sampledBuf + <usize>((ic * 9 + k) * hw << 2);

        const baseKy: f32 = <f32>(ky - 1);
        const baseKx: f32 = <f32>(kx - 1);

        for (let y: i32 = 0; y < h; y++) {
          const rowOff = y * w;
          for (let x: i32 = 0; x < w; x++) {
            const idx = rowOff + x;
            const off = <usize>(idx << 2);
            const py = <f32>y + baseKy + load<f32>(dyBase + off);
            const px = <f32>x + baseKx + load<f32>(dxBase + off);
            const mask = load<f32>(mBase + off);
            const val = bilinearSample(inPlane, h, w, py, px) * mask;
            store<f32>(dstBase + off, val);
          }
        }
      }
    }
  }

  // Step 2: 1x1 matrix multiplication across [cOut, cIn * 9] x [cIn * 9, hw] + bias
  const kDim = cIn * 9;
  for (let oc: i32 = 0; oc < cOut; oc++) {
    const bVal = load<f32>(bias + <usize>(oc << 2));
    const outBase = output + <usize>(oc * hw << 2);
    const wRow = weight + <usize>(oc * kDim << 2);

    for (let i: i32 = 0; i < hw; i++) {
      store<f32>(outBase + <usize>(i << 2), bVal);
    }

    for (let kk: i32 = 0; kk < kDim; kk++) {
      const wVal = load<f32>(wRow + <usize>(kk << 2));
      const sBase = sampledBuf + <usize>(kk * hw << 2);
      for (let i: i32 = 0; i < hw; i++) {
        const p = outBase + <usize>(i << 2);
        store<f32>(p, load<f32>(p) + wVal * load<f32>(sBase + <usize>(i << 2)));
      }
    }
  }
}

/// Analytical backward pass w.r.t. input, offsets (dy, dx), and modulation masks (m)
/// given upstream gradient dOut [cOut, H, W].
export function deformConv2dBackwardOffsets(
  input: usize,
  weight: usize,
  offsetMask: usize,
  dOut: usize,
  dInput: usize,
  dOffsetMask: usize,
  cIn: i32,
  cOut: i32,
  h: i32,
  w: i32
): void {
  const hw = h * w;
  const kDim = cIn * 9;
  zeroBuffer(dInput, cIn * hw);
  zeroBuffer(dOffsetMask, 27 * hw);

  for (let ic: i32 = 0; ic < cIn; ic++) {
    const inPlane = input + <usize>(ic * hw << 2);
    const dInPlane = dInput + <usize>(ic * hw << 2);

    for (let ky: i32 = 0; ky < 3; ky++) {
      for (let kx: i32 = 0; kx < 3; kx++) {
        const k = ky * 3 + kx;
        const dyBase = offsetMask + <usize>(k * hw << 2);
        const dxBase = offsetMask + <usize>((9 + k) * hw << 2);
        const mBase = offsetMask + <usize>((18 + k) * hw << 2);

        const dDyBase = dOffsetMask + <usize>(k * hw << 2);
        const dDxBase = dOffsetMask + <usize>((9 + k) * hw << 2);
        const dMBase = dOffsetMask + <usize>((18 + k) * hw << 2);

        const baseKy: f32 = <f32>(ky - 1);
        const baseKx: f32 = <f32>(kx - 1);

        for (let y: i32 = 0; y < h; y++) {
          const rowOff = y * w;
          for (let x: i32 = 0; x < w; x++) {
            const idx = rowOff + x;
            const off = <usize>(idx << 2);

            // Gradient w.r.t. modulated sampled value: sum_oc dOut[oc, y, x] * W[oc, ic, k]
            let dSampled: f32 = 0.0;
            const wColIdx = ic * 9 + k;
            for (let oc: i32 = 0; oc < cOut; oc++) {
              const gOut = load<f32>(dOut + <usize>((oc * hw + idx) << 2));
              const wVal = load<f32>(weight + <usize>((oc * kDim + wColIdx) << 2));
              dSampled += gOut * wVal;
            }

            const py = <f32>y + baseKy + load<f32>(dyBase + off);
            const px = <f32>x + baseKx + load<f32>(dxBase + off);
            const mask = load<f32>(mBase + off);

            if (py <= -1.0 || py >= <f32>h || px <= -1.0 || px >= <f32>w) {
              continue;
            }

            const yLow = <i32>Mathf.floor(py);
            const xLow = <i32>Mathf.floor(px);
            const yHigh = yLow + 1;
            const xHigh = xLow + 1;
            const ly = py - <f32>yLow;
            const lx = px - <f32>xLow;
            const hy: f32 = 1.0 - ly;
            const hx: f32 = 1.0 - lx;

            let v00: f32 = 0.0;
            let v01: f32 = 0.0;
            let v10: f32 = 0.0;
            let v11: f32 = 0.0;

            const dVal = dSampled * mask;
            if (yLow >= 0 && yLow < h) {
              const r = yLow * w;
              if (xLow >= 0 && xLow < w) {
                const p = <usize>((r + xLow) << 2);
                v00 = load<f32>(inPlane + p);
                store<f32>(dInPlane + p, load<f32>(dInPlane + p) + dVal * hy * hx);
              }
              if (xHigh >= 0 && xHigh < w) {
                const p = <usize>((r + xHigh) << 2);
                v01 = load<f32>(inPlane + p);
                store<f32>(dInPlane + p, load<f32>(dInPlane + p) + dVal * hy * lx);
              }
            }
            if (yHigh >= 0 && yHigh < h) {
              const r = yHigh * w;
              if (xLow >= 0 && xLow < w) {
                const p = <usize>((r + xLow) << 2);
                v10 = load<f32>(inPlane + p);
                store<f32>(dInPlane + p, load<f32>(dInPlane + p) + dVal * ly * hx);
              }
              if (xHigh >= 0 && xHigh < w) {
                const p = <usize>((r + xHigh) << 2);
                v11 = load<f32>(inPlane + p);
                store<f32>(dInPlane + p, load<f32>(dInPlane + p) + dVal * ly * lx);
              }
            }

            const rawSample = hy * hx * v00 + hy * lx * v01 + ly * hx * v10 + ly * lx * v11;
            const dRawY = (v10 - v00) * hx + (v11 - v01) * lx;
            const dRawX = (v01 - v00) * hy + (v11 - v10) * ly;

            store<f32>(dMBase + off, load<f32>(dMBase + off) + dSampled * rawSample);
            store<f32>(dDyBase + off, load<f32>(dDyBase + off) + dVal * dRawY);
            store<f32>(dDxBase + off, load<f32>(dDxBase + off) + dVal * dRawX);
          }
        }
      }
    }
  }
}
