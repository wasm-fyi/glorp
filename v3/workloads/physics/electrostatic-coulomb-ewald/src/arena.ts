// Static aligned linear-memory arena for Ewald electrostatics (zero GC/runtime overhead)
export const MAX_IONS: i32 = 512;
export const MAX_CELLS: i32 = 1000; // up to 10x10x10 spatial cells
export const MAX_KVECS: i32 = 4096;

export const POS_X_PTR: usize = memory.data(<usize>(MAX_IONS << 3));
export const POS_Y_PTR: usize = memory.data(<usize>(MAX_IONS << 3));
export const POS_Z_PTR: usize = memory.data(<usize>(MAX_IONS << 3));
export const CHARGE_PTR: usize = memory.data(<usize>(MAX_IONS << 3));

export const FRC_X_PTR: usize = memory.data(<usize>(MAX_IONS << 3));
export const FRC_Y_PTR: usize = memory.data(<usize>(MAX_IONS << 3));
export const FRC_Z_PTR: usize = memory.data(<usize>(MAX_IONS << 3));

export const CELL_HEAD_PTR: usize = memory.data(<usize>(MAX_CELLS << 2));
export const CELL_NEXT_PTR: usize = memory.data(<usize>(MAX_IONS << 2));

export const KVEC_X_PTR: usize = memory.data(<usize>(MAX_KVECS << 3));
export const KVEC_Y_PTR: usize = memory.data(<usize>(MAX_KVECS << 3));
export const KVEC_Z_PTR: usize = memory.data(<usize>(MAX_KVECS << 3));
export const KWEIGHT_PTR: usize = memory.data(<usize>(MAX_KVECS << 3));
export const KENER_PTR: usize = memory.data(<usize>(MAX_KVECS << 3));

export const SIN_KR_PTR: usize = memory.data(<usize>(MAX_IONS << 3));
export const COS_KR_PTR: usize = memory.data(<usize>(MAX_IONS << 3));

@inline
export function loadF64(base: usize, idx: i32): f64 {
  return load<f64>(base + <usize>(idx << 3));
}

@inline
export function storeF64(base: usize, idx: i32, val: f64): void {
  store<f64>(base + <usize>(idx << 3), val);
}

@inline
export function addF64(base: usize, idx: i32, delta: f64): void {
  const off = base + <usize>(idx << 3);
  store<f64>(off, load<f64>(off) + delta);
}

@inline
export function loadI32(base: usize, idx: i32): i32 {
  return load<i32>(base + <usize>(idx << 2));
}

@inline
export function storeI32(base: usize, idx: i32, val: i32): void {
  store<i32>(base + <usize>(idx << 2), val);
}

export function clearForces(n: i32): void {
  memory.fill(FRC_X_PTR, 0, <usize>(n << 3));
  memory.fill(FRC_Y_PTR, 0, <usize>(n << 3));
  memory.fill(FRC_Z_PTR, 0, <usize>(n << 3));
}

/**
 * SIMD relaxed-FMA dot product of two f64 arrays of length n.
 */
export function simdRelaxedDot(ptrA: usize, ptrB: usize, n: i32): f64 {
  let acc = f64x2.splat(0.0);
  let i: i32 = 0;
  for (; i + 1 < n; i += 2) {
    const off = <usize>(i << 3);
    const va = v128.load(ptrA + off);
    const vb = v128.load(ptrB + off);
    acc = f64x2.relaxed_madd(va, vb, acc);
  }
  let s = f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
  if (i < n) {
    s += loadF64(ptrA, i) * loadF64(ptrB, i);
  }
  return s;
}

/**
 * SIMD relaxed-FMA axpy: dst[i] += alpha * src[i].
 */
export function simdRelaxedAxpy(dstPtr: usize, alpha: f64, srcPtr: usize, n: i32): void {
  const va = f64x2.splat(alpha);
  let i: i32 = 0;
  for (; i + 1 < n; i += 2) {
    const off = <usize>(i << 3);
    const vx = v128.load(srcPtr + off);
    const vy = v128.load(dstPtr + off);
    v128.store(dstPtr + off, f64x2.relaxed_madd(va, vx, vy));
  }
  if (i < n) {
    addF64(dstPtr, i, alpha * loadF64(srcPtr, i));
  }
}
