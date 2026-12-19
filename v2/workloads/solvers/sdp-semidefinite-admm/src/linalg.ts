// Static memory layout & f64x2 SIMD matrix primitives for SDP ADMM (MAX_N = 32)
export const MAX_N: i32 = 32;
export const MAT_STRIDE: i32 = 32; // multiple of 2 for f64x2 SIMD
export const MAT_BYTES: i32 = MAX_N * MAT_STRIDE * 8;

export const MAT_W: usize = memory.data(MAT_BYTES);     // Graph adjacency weights
export const MAT_L: usize = memory.data(MAT_BYTES);     // Graph Laplacian L
export const MAT_C: usize = memory.data(MAT_BYTES);     // Cost matrix C = -0.25 * L
export const MAT_X: usize = memory.data(MAT_BYTES);     // Affine primal X
export const MAT_Z: usize = memory.data(MAT_BYTES);     // PSD primal Z
export const MAT_Z_PREV: usize = memory.data(MAT_BYTES);
export const MAT_Y: usize = memory.data(MAT_BYTES);     // Dual multiplier Y
export const MAT_X_HAT: usize = memory.data(MAT_BYTES); // Over-relaxed X
export const MAT_TMP: usize = memory.data(MAT_BYTES);   // Scratch / eigendecomp input
export const MAT_V: usize = memory.data(MAT_BYTES);     // Eigenvector matrix (columns = eigenvectors, stored transposed as rows for SIMD!)
export const MAT_DIFF: usize = memory.data(MAT_BYTES);

export const VEC_EIG: usize = memory.data(MAX_N * 8);
export const VEC_R: usize = memory.data(MAX_N * 8);
export const VEC_SPIN: usize = memory.data(MAX_N * 4); // i32 spins

@inline
export function matOff(row: i32, col: i32): usize {
  return (<usize>(row * MAT_STRIDE + col)) << 3;
}

export function matZero(ptr: usize, n: i32): void {
  const zero = f64x2.splat(0.0);
  const n2 = (n + 1) & ~1;
  for (let r: i32 = 0; r < n; r++) {
    const base = ptr + (<usize>(r * MAT_STRIDE) << 3);
    for (let c: i32 = 0; c < n2; c += 2) {
      v128.store(base + (<usize>c << 3), zero);
    }
  }
}

export function matSetIdentity(ptr: usize, n: i32): void {
  matZero(ptr, n);
  for (let i: i32 = 0; i < n; i++) {
    store<f64>(ptr + matOff(i, i), 1.0);
  }
}

export function matCopy(dst: usize, src: usize, n: i32): void {
  const n2 = (n + 1) & ~1;
  for (let r: i32 = 0; r < n; r++) {
    const rowOff = <usize>(r * MAT_STRIDE) << 3;
    for (let c: i32 = 0; c < n2; c += 2) {
      const off = rowOff + (<usize>c << 3);
      v128.store(dst + off, v128.load(src + off));
    }
  }
}

export function matSymmetrize(ptr: usize, n: i32): void {
  for (let i: i32 = 0; i < n; i++) {
    for (let j: i32 = i + 1; j < n; j++) {
      const off1 = ptr + matOff(i, j);
      const off2 = ptr + matOff(j, i);
      const avg = 0.5 * (load<f64>(off1) + load<f64>(off2));
      store<f64>(off1, avg);
      store<f64>(off2, avg);
    }
  }
}

export function matFrobDot(a: usize, b: usize, n: i32): f64 {
  let acc = f64x2.splat(0.0);
  const n2 = (n + 1) & ~1;
  for (let r: i32 = 0; r < n; r++) {
    const rowOff = <usize>(r * MAT_STRIDE) << 3;
    for (let c: i32 = 0; c < n2; c += 2) {
      const off = rowOff + (<usize>c << 3);
      const va = v128.load(a + off);
      const vb = v128.load(b + off);
      acc = f64x2.add(acc, f64x2.mul(va, vb));
    }
  }
  return f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
}

export function matFrobDiffNormSq(a: usize, b: usize, n: i32): f64 {
  let acc = f64x2.splat(0.0);
  const n2 = (n + 1) & ~1;
  for (let r: i32 = 0; r < n; r++) {
    const rowOff = <usize>(r * MAT_STRIDE) << 3;
    for (let c: i32 = 0; c < n2; c += 2) {
      const off = rowOff + (<usize>c << 3);
      const d = f64x2.sub(v128.load(a + off), v128.load(b + off));
      acc = f64x2.add(acc, f64x2.mul(d, d));
    }
  }
  return f64x2.extract_lane(acc, 0) + f64x2.extract_lane(acc, 1);
}
