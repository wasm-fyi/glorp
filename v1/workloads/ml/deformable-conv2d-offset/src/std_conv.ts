import { siluf } from "./math_rng";

/// Standard 3x3 Conv2D (NCHW layout with N=1, padding=1, stride=1)
/// weight shape: [C_out, C_in, 3, 3]
export function conv2d3x3(
  input: usize,
  weight: usize,
  bias: usize,
  output: usize,
  cIn: i32,
  cOut: i32,
  h: i32,
  w: i32
): void {
  const hw = h * w;
  for (let oc: i32 = 0; oc < cOut; oc++) {
    const bVal = load<f32>(bias + <usize>(oc << 2));
    const outBase = output + <usize>(oc * hw << 2);
    const wOcBase = oc * cIn * 9;

    for (let y: i32 = 0; y < h; y++) {
      for (let x: i32 = 0; x < w; x++) {
        let acc: f32 = bVal;
        for (let ic: i32 = 0; ic < cIn; ic++) {
          const inBase = input + <usize>(ic * hw << 2);
          const wIcBase = wOcBase + ic * 9;
          for (let ky: i32 = 0; ky < 3; ky++) {
            const iy = y + ky - 1;
            if (iy < 0 || iy >= h) continue;
            const rowOff = iy * w;
            for (let kx: i32 = 0; kx < 3; kx++) {
              const ix = x + kx - 1;
              if (ix < 0 || ix >= w) continue;
              const xv = load<f32>(inBase + <usize>((rowOff + ix) << 2));
              const wv = load<f32>(weight + <usize>((wIcBase + ky * 3 + kx) << 2));
              acc += xv * wv;
            }
          }
        }
        store<f32>(outBase + <usize>((y * w + x) << 2), acc);
      }
    }
  }
}

/// Per-channel spatial layer/group normalization + SiLU activation (in-place)
export function groupNormSilu(
  data: usize,
  c: i32,
  h: i32,
  w: i32,
  groups: i32
): void {
  const hw = h * w;
  const cPerG = c / groups;
  const groupElems = cPerG * hw;
  const invN: f32 = 1.0 / <f32>groupElems;

  for (let g: i32 = 0; g < groups; g++) {
    const startC = g * cPerG;
    let sum: f32 = 0.0;
    for (let ch: i32 = 0; ch < cPerG; ch++) {
      const base = data + <usize>((startC + ch) * hw << 2);
      for (let i: i32 = 0; i < hw; i++) {
        sum += load<f32>(base + <usize>(i << 2));
      }
    }
    const mean = sum * invN;

    let varAcc: f32 = 0.0;
    for (let ch: i32 = 0; ch < cPerG; ch++) {
      const base = data + <usize>((startC + ch) * hw << 2);
      for (let i: i32 = 0; i < hw; i++) {
        const d = load<f32>(base + <usize>(i << 2)) - mean;
        varAcc += d * d;
      }
    }
    const invStd: f32 = 1.0 / Mathf.sqrt(varAcc * invN + 1e-5);

    for (let ch: i32 = 0; ch < cPerG; ch++) {
      const base = data + <usize>((startC + ch) * hw << 2);
      for (let i: i32 = 0; i < hw; i++) {
        const p = base + <usize>(i << 2);
        const norm = (load<f32>(p) - mean) * invStd;
        store<f32>(p, siluf(norm));
      }
    }
  }
}

/// 2x2 average pooling downsample: [C, H, W] -> [C, H/2, W/2]
export function avgPool2x2(
  input: usize,
  output: usize,
  c: i32,
  h: i32,
  w: i32
): void {
  const oh = h >> 1;
  const ow = w >> 1;
  const hwIn = h * w;
  const hwOut = oh * ow;
  for (let ch: i32 = 0; ch < c; ch++) {
    const inBase = input + <usize>(ch * hwIn << 2);
    const outBase = output + <usize>(ch * hwOut << 2);
    for (let y: i32 = 0; y < oh; y++) {
      const iy = y << 1;
      for (let x: i32 = 0; x < ow; x++) {
        const ix = x << 1;
        const v00 = load<f32>(inBase + <usize>((iy * w + ix) << 2));
        const v01 = load<f32>(inBase + <usize>((iy * w + ix + 1) << 2));
        const v10 = load<f32>(inBase + <usize>(((iy + 1) * w + ix) << 2));
        const v11 = load<f32>(inBase + <usize>(((iy + 1) * w + ix + 1) << 2));
        store<f32>(outBase + <usize>((y * ow + x) << 2), 0.25 * (v00 + v01 + v10 + v11));
      }
    }
  }
}
