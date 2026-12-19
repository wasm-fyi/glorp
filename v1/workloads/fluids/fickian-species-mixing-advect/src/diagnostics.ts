import { NX, NY, N_CELLS, getC } from "./grid";

export let gMass0: f64 = 0.0;
export let gMass1: f64 = 0.0;
export let gMass2: f64 = 0.0;
export let gMass3: f64 = 0.0;
export let gVar3: f64 = 0.0;
export let gMinVal: f64 = 1e30;
export let gFieldHash: u64 = 14695981039346656037;

@inline
export function fnv1a64(h: u64, v: u64): u64 {
  for (let s: u32 = 0; s < 64; s += 8) {
    h ^= (v >> s) & 0xff;
    h *= 1099511628211;
  }
  return h;
}

@inline
export function hashF64(h: u64, x: f64, scale: f64): u64 {
  const scaled: f64 = x * scale;
  const q: i64 = <i64>(scaled >= 0.0 ? scaled + 0.5 : scaled - 0.5);
  return fnv1a64(h, <u64>q);
}

export function summarizeSpecies(base: usize): void {
  let s0: f64 = 0.0;
  let s1: f64 = 0.0;
  let s2: f64 = 0.0;
  let s3: f64 = 0.0;
  let minV: f64 = 1e30;
  let fh: u64 = 14695981039346656037;

  for (let y: i32 = 0; y < NY; y++) {
    for (let x: i32 = 0; x < NX; x++) {
      const c0: f64 = getC(base, x, y, 0);
      const c1: f64 = getC(base, x, y, 1);
      const c2: f64 = getC(base, x, y, 2);
      const c3: f64 = getC(base, x, y, 3);
      s0 += c0;
      s1 += c1;
      s2 += c2;
      s3 += c3;
      if (c0 < minV) minV = c0;
      if (c1 < minV) minV = c1;
      if (c2 < minV) minV = c2;
      if (c3 < minV) minV = c3;
      if (((x + y) & 3) == 0) {
        fh = hashF64(fh, c0, 1e6);
        fh = hashF64(fh, c2, 1e6);
        fh = hashF64(fh, c3, 1e6);
      }
    }
  }

  const invN: f64 = 1.0 / <f64>N_CELLS;
  gMass0 = s0 * invN;
  gMass1 = s1 * invN;
  gMass2 = s2 * invN;
  gMass3 = s3 * invN;
  gMinVal = minV;
  gFieldHash = fh;

  const mean3: f64 = gMass3;
  let v3: f64 = 0.0;
  for (let y: i32 = 0; y < NY; y++) {
    for (let x: i32 = 0; x < NX; x++) {
      const d: f64 = getC(base, x, y, 3) - mean3;
      v3 += d * d;
    }
  }
  gVar3 = v3 * invN;
}
