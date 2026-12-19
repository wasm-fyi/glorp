// SIMD128 vector primitives and k-means trainer for coarse & subspace codebooks

@inline
export function l2SqSimd(aPtr: usize, bPtr: usize, dim: i32): f32 {
  let acc = f32x4.splat(0.0);
  let i: i32 = 0;
  for (; i + 3 < dim; i += 4) {
    const va = v128.load(aPtr + ((<usize>i) << 2));
    const vb = v128.load(bPtr + ((<usize>i) << 2));
    const diff = f32x4.sub(va, vb);
    acc = f32x4.add(acc, f32x4.mul(diff, diff));
  }
  let sum =
    f32x4.extract_lane(acc, 0) +
    f32x4.extract_lane(acc, 1) +
    f32x4.extract_lane(acc, 2) +
    f32x4.extract_lane(acc, 3);
  for (; i < dim; i++) {
    const d = load<f32>(aPtr + ((<usize>i) << 2)) - load<f32>(bPtr + ((<usize>i) << 2));
    sum += d * d;
  }
  return sum;
}

@inline
export function vecSubSimd(dstPtr: usize, aPtr: usize, bPtr: usize, dim: i32): void {
  let i: i32 = 0;
  for (; i + 3 < dim; i += 4) {
    const off = (<usize>i) << 2;
    const va = v128.load(aPtr + off);
    const vb = v128.load(bPtr + off);
    v128.store(dstPtr + off, f32x4.sub(va, vb));
  }
  for (; i < dim; i++) {
    const off = (<usize>i) << 2;
    store<f32>(dstPtr + off, load<f32>(aPtr + off) - load<f32>(bPtr + off));
  }
}

@inline
export function vecAccumSimd(dstPtr: usize, srcPtr: usize, dim: i32): void {
  let i: i32 = 0;
  for (; i + 3 < dim; i += 4) {
    const off = (<usize>i) << 2;
    const vd = v128.load(dstPtr + off);
    const vs = v128.load(srcPtr + off);
    v128.store(dstPtr + off, f32x4.add(vd, vs));
  }
  for (; i < dim; i++) {
    const off = (<usize>i) << 2;
    store<f32>(dstPtr + off, load<f32>(dstPtr + off) + load<f32>(srcPtr + off));
  }
}

// Run Lloyd k-means on `n` vectors of dimension `dim` into `k` centroids.
// `scratchSumPtr` must hold k * dim f32s; `countsPtr` must hold k i32s; `assignPtr` must hold n i32s.
export function trainKMeans(
  vecsPtr: usize,
  vecStrideBytes: usize,
  vecOffsetBytes: usize,
  n: i32,
  dim: i32,
  k: i32,
  iters: i32,
  centroidsPtr: usize,
  scratchSumPtr: usize,
  countsPtr: usize,
  assignPtr: usize
): void {
  const dimBytes = (<usize>dim) << 2;

  // Deterministic strided seed initialization
  const step = n / k;
  for (let c: i32 = 0; c < k; c++) {
    const srcIdx = (c * step + (c * 7) % (step > 0 ? step : 1)) % n;
    const src = vecsPtr + (<usize>srcIdx) * vecStrideBytes + vecOffsetBytes;
    const dst = centroidsPtr + (<usize>c) * dimBytes;
    memory.copy(dst, src, dimBytes);
  }

  for (let it: i32 = 0; it < iters; it++) {
    memory.fill(scratchSumPtr, 0, (<usize>k) * dimBytes);
    memory.fill(countsPtr, 0, (<usize>k) << 2);

    // Assignment + accumulation step
    for (let i: i32 = 0; i < n; i++) {
      const vp = vecsPtr + (<usize>i) * vecStrideBytes + vecOffsetBytes;
      let bestC: i32 = 0;
      let bestD: f32 = l2SqSimd(vp, centroidsPtr, dim);
      for (let c: i32 = 1; c < k; c++) {
        const d = l2SqSimd(vp, centroidsPtr + (<usize>c) * dimBytes, dim);
        if (d < bestD) {
          bestD = d;
          bestC = c;
        }
      }
      store<i32>(assignPtr + ((<usize>i) << 2), bestC);
      const cntPtr = countsPtr + ((<usize>bestC) << 2);
      store<i32>(cntPtr, load<i32>(cntPtr) + 1);
      vecAccumSimd(scratchSumPtr + (<usize>bestC) * dimBytes, vp, dim);
    }

    // Update centroids
    for (let c: i32 = 0; c < k; c++) {
      const cnt = load<i32>(countsPtr + ((<usize>c) << 2));
      const cPtr = centroidsPtr + (<usize>c) * dimBytes;
      const sPtr = scratchSumPtr + (<usize>c) * dimBytes;
      if (cnt > 0) {
        const inv = <f32>1.0 / <f32>cnt;
        const invVec = f32x4.splat(inv);
        let d: i32 = 0;
        for (; d + 3 < dim; d += 4) {
          const off = (<usize>d) << 2;
          v128.store(cPtr + off, f32x4.mul(v128.load(sPtr + off), invVec));
        }
        for (; d < dim; d++) {
          const off = (<usize>d) << 2;
          store<f32>(cPtr + off, load<f32>(sPtr + off) * inv);
        }
      } else {
        // Re-seed empty cluster deterministically
        const reseedIdx = ((c * 13 + it * 31) % n);
        const src = vecsPtr + (<usize>reseedIdx) * vecStrideBytes + vecOffsetBytes;
        memory.copy(cPtr, src, dimBytes);
      }
    }
  }
}
