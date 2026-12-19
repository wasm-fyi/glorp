import {
  N_GRID,
  N_CELLS,
  PI,
  specHRe,
  specHIm,
  specDxRe,
  specDxIm,
  specDzRe,
  specDzIm,
  specSxRe,
  specSxIm,
  specSzRe,
  specSzIm,
  normalRGBA,
} from "./spectrum";

const LOG2_N: i32 = 6; // 2^6 = 64
const bitRev = new StaticArray<i32>(N_GRID);
const twRe = new StaticArray<f32>(N_GRID >> 1);
const twIm = new StaticArray<f32>(N_GRID >> 1);
const tmpRe = new StaticArray<f32>(N_CELLS);
const tmpIm = new StaticArray<f32>(N_CELLS);

export function initFFT64Tables(): void {
  for (let i: i32 = 0; i < N_GRID; i++) {
    let r: i32 = 0;
    let x = i;
    for (let b: i32 = 0; b < LOG2_N; b++) {
      r = (r << 1) | (x & 1);
      x >>= 1;
    }
    unchecked((bitRev[i] = r));
  }
  const half = N_GRID >> 1;
  for (let k: i32 = 0; k < half; k++) {
    // Inverse FFT twiddle: exp(+i * 2*pi*k / N)
    const ang = (<f32>2.0 * PI * <f32>k) / <f32>N_GRID;
    unchecked((twRe[k] = Mathf.cos(ang)));
    unchecked((twIm[k] = Mathf.sin(ang)));
  }
}

// 1D in-place radix-2 IFFT along a strided/contiguous slice in re/im starting at offset
function fft1dRow(re: StaticArray<f32>, im: StaticArray<f32>, base: i32): void {
  // Bit-reversal permutation
  for (let i: i32 = 0; i < N_GRID; i++) {
    const j = unchecked(bitRev[i]);
    if (i < j) {
      const a = base + i;
      const b = base + j;
      const tr = unchecked(re[a]);
      const ti = unchecked(im[a]);
      unchecked((re[a] = re[b]));
      unchecked((im[a] = im[b]));
      unchecked((re[b] = tr));
      unchecked((im[b] = ti));
    }
  }

  for (let size: i32 = 2; size <= N_GRID; size <<= 1) {
    const half = size >> 1;
    const step = N_GRID / size;
    for (let start: i32 = 0; start < N_GRID; start += size) {
      let twIdx: i32 = 0;
      for (let k: i32 = 0; k < half; k++) {
        const i0 = base + start + k;
        const i1 = i0 + half;
        const wr = unchecked(twRe[twIdx]);
        const wi = unchecked(twIm[twIdx]);
        const xr = unchecked(re[i1]);
        const xi = unchecked(im[i1]);
        const tr = wr * xr - wi * xi;
        const ti = wr * xi + wi * xr;
        const ur = unchecked(re[i0]);
        const ui = unchecked(im[i0]);
        unchecked((re[i0] = ur + tr));
        unchecked((im[i0] = ui + ti));
        unchecked((re[i1] = ur - tr));
        unchecked((im[i1] = ui - ti));
        twIdx += step;
      }
    }
  }
}

// Transpose 64x64 complex field using 4-wide SIMD128 register blocks or contiguous writes
function transposeComplex(
  srcRe: StaticArray<f32>,
  srcIm: StaticArray<f32>,
  dstRe: StaticArray<f32>,
  dstIm: StaticArray<f32>
): void {
  for (let r: i32 = 0; r < N_GRID; r++) {
    const rowOff = r * N_GRID;
    for (let c: i32 = 0; c < N_GRID; c++) {
      const dstIdx = c * N_GRID + r;
      const srcIdx = rowOff + c;
      unchecked((dstRe[dstIdx] = srcRe[srcIdx]));
      unchecked((dstIm[dstIdx] = srcIm[srcIdx]));
    }
  }
}

// Runs 2D IFFT and applies (-1)^(x+z) checkerboard sign shift for centered k-space
export function ifft2dField(re: StaticArray<f32>, im: StaticArray<f32>): void {
  for (let r: i32 = 0; r < N_GRID; r++) {
    fft1dRow(re, im, r * N_GRID);
  }
  transposeComplex(re, im, tmpRe, tmpIm);
  for (let r: i32 = 0; r < N_GRID; r++) {
    fft1dRow(tmpRe, tmpIm, r * N_GRID);
  }
  transposeComplex(tmpRe, tmpIm, re, im);

  // SIMD128 alternating sign checkerboard shift [ +1, -1, +1, -1 ] / [ -1, +1, -1, +1 ]
  const rePtr = changetype<usize>(re);
  const imPtr = changetype<usize>(im);
  const evenMask = f32x4(1.0, -1.0, 1.0, -1.0);
  const oddMask = f32x4(-1.0, 1.0, -1.0, 1.0);

  for (let z: i32 = 0; z < N_GRID; z++) {
    const mask = (z & 1) == 0 ? evenMask : oddMask;
    const rowBase = z * N_GRID;
    for (let x: i32 = 0; x < N_GRID; x += 4) {
      const off = <usize>((rowBase + x) << 2);
      v128.store(rePtr + off, f32x4.mul(v128.load(rePtr + off), mask));
      v128.store(imPtr + off, f32x4.mul(v128.load(imPtr + off), mask));
    }
  }
}

// Synthesizes normals, chop displacement Jacobian foam factor, and saturating-float-to-int RGBA8 packing
export function synthesizeSurfaceField(lambdaChop: f32): f64 {
  const stepInv = <f32>N_GRID / <f32>128.0; // inverse grid spacing 1/dx
  let energySum: f64 = 0.0;
  const rgbaPtr = changetype<usize>(normalRGBA);

  for (let z: i32 = 0; z < N_GRID; z++) {
    const zPrev = (z - 1) & (N_GRID - 1);
    const zNext = (z + 1) & (N_GRID - 1);
    for (let x: i32 = 0; x < N_GRID; x++) {
      const xPrev = (x - 1) & (N_GRID - 1);
      const xNext = (x + 1) & (N_GRID - 1);
      const idx = z * N_GRID + x;

      const h = unchecked(specHRe[idx]);
      const dxVal = unchecked(specDxRe[idx]) * lambdaChop;
      const dzVal = unchecked(specDzRe[idx]) * lambdaChop;
      const sx = unchecked(specSxRe[idx]);
      const sz = unchecked(specSzRe[idx]);

      // Surface normal (-sx, 1, -sz) normalized
      const invLen = <f32>1.0 / Mathf.sqrt(sx * sx + <f32>1.0 + sz * sz);
      const nx = -sx * invLen;
      const ny = invLen;
      const nz = -sz * invLen;

      // Finite-difference chop Jacobian J = Jxx * Jzz - Jxz^2 for whitecap crest folding
      const dDx_dx =
        (unchecked(specDxRe[z * N_GRID + xNext]) - unchecked(specDxRe[z * N_GRID + xPrev])) *
        <f32>0.5 *
        stepInv;
      const dDz_dz =
        (unchecked(specDzRe[zNext * N_GRID + x]) - unchecked(specDzRe[zPrev * N_GRID + x])) *
        <f32>0.5 *
        stepInv;
      const dDx_dz =
        (unchecked(specDxRe[zNext * N_GRID + x]) - unchecked(specDxRe[zPrev * N_GRID + x])) *
        <f32>0.5 *
        stepInv;

      const jDet =
        (<f32>1.0 + lambdaChop * dDx_dx) * (<f32>1.0 + lambdaChop * dDz_dz) -
        lambdaChop * lambdaChop * dDx_dz * dDx_dz;
      const foam = jDet < <f32>0.45 ? (<f32>0.45 - jDet) : <f32>0.0;

      // Saturating float-to-int quantization (emits i32.trunc_sat_f32_s under nontrapping-f2i)
      let qx = <i32>((nx * <f32>0.5 + <f32>0.5) * <f32>255.0);
      let qy = <i32>((ny * <f32>0.5 + <f32>0.5) * <f32>255.0);
      let qz = <i32>((nz * <f32>0.5 + <f32>0.5) * <f32>255.0);
      let qf = <i32>(foam * <f32>255.0);

      if (qx < 0) qx = 0; else if (qx > 255) qx = 255;
      if (qy < 0) qy = 0; else if (qy > 255) qy = 255;
      if (qz < 0) qz = 0; else if (qz > 255) qz = 255;
      if (qf < 0) qf = 0; else if (qf > 255) qf = 255;

      const outOff = rgbaPtr + <usize>(idx << 2);
      store<u8>(outOff, <u8>qx);
      store<u8>(outOff + 1, <u8>qy);
      store<u8>(outOff + 2, <u8>qz);
      store<u8>(outOff + 3, <u8>qf);

      energySum += <f64>(h * h + dxVal * dxVal + dzVal * dzVal + foam);
    }
  }
  return energySum;
}
