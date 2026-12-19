export const M: i32 = 128;
export const N: i32 = 128;

export const KERNEL_LAPLACE_SLP: i32 = 0;
export const KERNEL_YUKAWA: i32 = 1;
export const KERNEL_LAPLACE_DLP: i32 = 2;

const INV_4PI: f64 = 0.07957747154594767;
const YUKAWA_KAPPA: f64 = 0.45;

// Target points X (M x f64 for x, y, z) and Source points Y + normals NY (N x f64)
// Stored in Structure-of-Arrays for clean f64x2 SIMD128 vectorization
const XX_PTR: usize = memory.data(128 * 8);
const XY_PTR: usize = memory.data(128 * 8);
const XZ_PTR: usize = memory.data(128 * 8);

const YX_PTR: usize = memory.data(128 * 8);
const YY_PTR: usize = memory.data(128 * 8);
const YZ_PTR: usize = memory.data(128 * 8);

const NYX_PTR: usize = memory.data(128 * 8);
const NYY_PTR: usize = memory.data(128 * 8);
const NYZ_PTR: usize = memory.data(128 * 8);

export function initClusters(): void {
  const golden: f64 = 2.399963229728653; // pi * (3 - sqrt(5))
  // Target cluster: unit-radius Fibonacci sphere centered at (0, 0, 0)
  for (let i: i32 = 0; i < M; i++) {
    const t: f64 = (<f64>i + 0.5) / <f64>M;
    const z: f64 = 1.0 - 2.0 * t;
    const r: f64 = Math.sqrt(Math.max(0.0, 1.0 - z * z));
    const theta: f64 = golden * <f64>i;
    const off: usize = <usize>i << 3;
    store<f64>(XX_PTR + off, r * Math.cos(theta));
    store<f64>(XY_PTR + off, r * Math.sin(theta));
    store<f64>(XZ_PTR + off, z);
  }
  // Admissible separated source cluster: radius 1.1 Fibonacci sphere centered at (3.2, 0.9, -0.6)
  for (let j: i32 = 0; j < N; j++) {
    const t: f64 = (<f64>j + 0.5) / <f64>N;
    const nz: f64 = 1.0 - 2.0 * t;
    const r: f64 = Math.sqrt(Math.max(0.0, 1.0 - nz * nz));
    const theta: f64 = golden * <f64>j + 0.41;
    const nx: f64 = r * Math.cos(theta);
    const ny: f64 = r * Math.sin(theta);
    const off: usize = <usize>j << 3;
    store<f64>(NYX_PTR + off, nx);
    store<f64>(NYY_PTR + off, ny);
    store<f64>(NYZ_PTR + off, nz);
    store<f64>(YX_PTR + off, 3.2 + 1.1 * nx);
    store<f64>(YY_PTR + off, 0.9 + 1.1 * ny);
    store<f64>(YZ_PTR + off, -0.6 + 1.1 * nz);
  }
}

@inline
export function evalKernelEntry(i: i32, j: i32, kind: i32): f64 {
  const ioff: usize = <usize>i << 3;
  const joff: usize = <usize>j << 3;
  const dx: f64 = load<f64>(XX_PTR + ioff) - load<f64>(YX_PTR + joff);
  const dy: f64 = load<f64>(XY_PTR + ioff) - load<f64>(YY_PTR + joff);
  const dz: f64 = load<f64>(XZ_PTR + ioff) - load<f64>(YZ_PTR + joff);
  const r2: f64 = dx * dx + dy * dy + dz * dz;
  const r: f64 = Math.sqrt(r2);
  if (kind == KERNEL_LAPLACE_SLP) {
    return INV_4PI / r;
  } else if (kind == KERNEL_YUKAWA) {
    return Math.exp(-YUKAWA_KAPPA * r) * INV_4PI / r;
  } else {
    const dotN: f64 = dx * load<f64>(NYX_PTR + joff)
                    + dy * load<f64>(NYY_PTR + joff)
                    + dz * load<f64>(NYZ_PTR + joff);
    return (dotN * INV_4PI) / (r2 * r);
  }
}

// Lazy row evaluation A[i, 0..N-1] accelerated with f64x2 SIMD128
export function evalKernelRow(i: i32, kind: i32, outPtr: usize): void {
  const ioff: usize = <usize>i << 3;
  const vx: v128 = f64x2.splat(load<f64>(XX_PTR + ioff));
  const vy: v128 = f64x2.splat(load<f64>(XY_PTR + ioff));
  const vz: v128 = f64x2.splat(load<f64>(XZ_PTR + ioff));
  const vInv4Pi: v128 = f64x2.splat(INV_4PI);

  for (let j: i32 = 0; j < N; j += 2) {
    const joff: usize = <usize>j << 3;
    const dx: v128 = f64x2.sub(vx, v128.load(YX_PTR + joff));
    const dy: v128 = f64x2.sub(vy, v128.load(YY_PTR + joff));
    const dz: v128 = f64x2.sub(vz, v128.load(YZ_PTR + joff));
    const r2: v128 = f64x2.add(f64x2.add(f64x2.mul(dx, dx), f64x2.mul(dy, dy)), f64x2.mul(dz, dz));
    const r: v128 = f64x2.sqrt(r2);

    if (kind == KERNEL_LAPLACE_SLP) {
      v128.store(outPtr + joff, f64x2.div(vInv4Pi, r));
    } else if (kind == KERNEL_YUKAWA) {
      const r0: f64 = f64x2.extract_lane(r, 0);
      const r1: f64 = f64x2.extract_lane(r, 1);
      store<f64>(outPtr + joff, Math.exp(-YUKAWA_KAPPA * r0) * INV_4PI / r0);
      store<f64>(outPtr + joff + 8, Math.exp(-YUKAWA_KAPPA * r1) * INV_4PI / r1);
    } else {
      const dotN: v128 = f64x2.add(
        f64x2.add(f64x2.mul(dx, v128.load(NYX_PTR + joff)), f64x2.mul(dy, v128.load(NYY_PTR + joff))),
        f64x2.mul(dz, v128.load(NYZ_PTR + joff))
      );
      const denom: v128 = f64x2.mul(r2, r);
      v128.store(outPtr + joff, f64x2.div(f64x2.mul(dotN, vInv4Pi), denom));
    }
  }
}

// Lazy column evaluation A[0..M-1, j] accelerated with f64x2 SIMD128
export function evalKernelCol(j: i32, kind: i32, outPtr: usize): void {
  const joff: usize = <usize>j << 3;
  const vx: v128 = f64x2.splat(load<f64>(YX_PTR + joff));
  const vy: v128 = f64x2.splat(load<f64>(YY_PTR + joff));
  const vz: v128 = f64x2.splat(load<f64>(YZ_PTR + joff));
  const vInv4Pi: v128 = f64x2.splat(INV_4PI);

  const nyx: v128 = f64x2.splat(load<f64>(NYX_PTR + joff));
  const nyy: v128 = f64x2.splat(load<f64>(NYY_PTR + joff));
  const nyz: v128 = f64x2.splat(load<f64>(NYZ_PTR + joff));

  for (let i: i32 = 0; i < M; i += 2) {
    const ioff: usize = <usize>i << 3;
    const dx: v128 = f64x2.sub(v128.load(XX_PTR + ioff), vx);
    const dy: v128 = f64x2.sub(v128.load(XY_PTR + ioff), vy);
    const dz: v128 = f64x2.sub(v128.load(XZ_PTR + ioff), vz);
    const r2: v128 = f64x2.add(f64x2.add(f64x2.mul(dx, dx), f64x2.mul(dy, dy)), f64x2.mul(dz, dz));
    const r: v128 = f64x2.sqrt(r2);

    if (kind == KERNEL_LAPLACE_SLP) {
      v128.store(outPtr + ioff, f64x2.div(vInv4Pi, r));
    } else if (kind == KERNEL_YUKAWA) {
      const r0: f64 = f64x2.extract_lane(r, 0);
      const r1: f64 = f64x2.extract_lane(r, 1);
      store<f64>(outPtr + ioff, Math.exp(-YUKAWA_KAPPA * r0) * INV_4PI / r0);
      store<f64>(outPtr + ioff + 8, Math.exp(-YUKAWA_KAPPA * r1) * INV_4PI / r1);
    } else {
      const dotN: v128 = f64x2.add(
        f64x2.add(f64x2.mul(dx, nyx), f64x2.mul(dy, nyy)),
        f64x2.mul(dz, nyz)
      );
      const denom: v128 = f64x2.mul(r2, r);
      v128.store(outPtr + ioff, f64x2.div(f64x2.mul(dotN, vInv4Pi), denom));
    }
  }
}
