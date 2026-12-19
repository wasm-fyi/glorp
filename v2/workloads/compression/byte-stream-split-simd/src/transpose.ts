/**
 * Parquet BYTE_STREAM_SPLIT SIMD128 encoder/decoder for f32 (4-stream) and f64 (8-stream).
 */

@inline
export function encodeF32ByteStreamSplit(srcPtr: usize, dstPtr: usize, count: i32): void {
  const s0 = dstPtr;
  const s1 = dstPtr + <usize>count;
  const s2 = dstPtr + <usize>(count * 2);
  const s3 = dstPtr + <usize>(count * 3);

  let i: i32 = 0;
  const simdLimit = count & ~15;

  while (i < simdLimit) {
    const p = srcPtr + <usize>(i * 4);
    const v0 = v128.load(p);
    const v1 = v128.load(p + 16);
    const v2 = v128.load(p + 32);
    const v3 = v128.load(p + 48);

    const t0 = i8x16.shuffle(v0, v1, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29);
    const t1 = i8x16.shuffle(v2, v3, 0, 4, 8, 12, 16, 20, 24, 28, 1, 5, 9, 13, 17, 21, 25, 29);
    const t2 = i8x16.shuffle(v0, v1, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31);
    const t3 = i8x16.shuffle(v2, v3, 2, 6, 10, 14, 18, 22, 26, 30, 3, 7, 11, 15, 19, 23, 27, 31);

    v128.store(s0 + <usize>i, i8x16.shuffle(t0, t1, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23));
    v128.store(s1 + <usize>i, i8x16.shuffle(t0, t1, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31));
    v128.store(s2 + <usize>i, i8x16.shuffle(t2, t3, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23));
    v128.store(s3 + <usize>i, i8x16.shuffle(t2, t3, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31));
    i += 16;
  }

  while (i < count) {
    const p = srcPtr + <usize>(i * 4);
    store<u8>(s0 + <usize>i, load<u8>(p, 0));
    store<u8>(s1 + <usize>i, load<u8>(p, 1));
    store<u8>(s2 + <usize>i, load<u8>(p, 2));
    store<u8>(s3 + <usize>i, load<u8>(p, 3));
    i++;
  }
}

@inline
export function decodeF32ByteStreamSplit(srcPtr: usize, dstPtr: usize, count: i32): void {
  const s0 = srcPtr;
  const s1 = srcPtr + <usize>count;
  const s2 = srcPtr + <usize>(count * 2);
  const s3 = srcPtr + <usize>(count * 3);

  let i: i32 = 0;
  const simdLimit = count & ~15;

  while (i < simdLimit) {
    const b0 = v128.load(s0 + <usize>i);
    const b1 = v128.load(s1 + <usize>i);
    const b2 = v128.load(s2 + <usize>i);
    const b3 = v128.load(s3 + <usize>i);

    const p01Lo = i8x16.shuffle(b0, b1, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23);
    const p01Hi = i8x16.shuffle(b0, b1, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31);
    const p23Lo = i8x16.shuffle(b2, b3, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23);
    const p23Hi = i8x16.shuffle(b2, b3, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31);

    const p = dstPtr + <usize>(i * 4);
    v128.store(p, i8x16.shuffle(p01Lo, p23Lo, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23));
    v128.store(p + 16, i8x16.shuffle(p01Lo, p23Lo, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31));
    v128.store(p + 32, i8x16.shuffle(p01Hi, p23Hi, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23));
    v128.store(p + 48, i8x16.shuffle(p01Hi, p23Hi, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31));
    i += 16;
  }

  while (i < count) {
    const p = dstPtr + <usize>(i * 4);
    store<u8>(p, load<u8>(s0 + <usize>i), 0);
    store<u8>(p, load<u8>(s1 + <usize>i), 1);
    store<u8>(p, load<u8>(s2 + <usize>i), 2);
    store<u8>(p, load<u8>(s3 + <usize>i), 3);
    i++;
  }
}

@inline
export function encodeF64ByteStreamSplit(srcPtr: usize, dstPtr: usize, count: i32): void {
  const c = <usize>count;
  let i: i32 = 0;
  const simdLimit = count & ~15;

  while (i < simdLimit) {
    const p = srcPtr + <usize>(i * 8);
    const v0 = v128.load(p);
    const v1 = v128.load(p + 16);
    const v2 = v128.load(p + 32);
    const v3 = v128.load(p + 48);
    const v4 = v128.load(p + 64);
    const v5 = v128.load(p + 80);
    const v6 = v128.load(p + 96);
    const v7 = v128.load(p + 112);

    // Stage 1: pair (v0,v1), (v2,v3), (v4,v5), (v6,v7) -> 4-byte groups for bytes 0..3 and 4..7
    const a0 = i8x16.shuffle(v0, v1, 0, 8, 16, 24, 1, 9, 17, 25, 2, 10, 18, 26, 3, 11, 19, 27);
    const b0 = i8x16.shuffle(v0, v1, 4, 12, 20, 28, 5, 13, 21, 29, 6, 14, 22, 30, 7, 15, 23, 31);
    const a1 = i8x16.shuffle(v2, v3, 0, 8, 16, 24, 1, 9, 17, 25, 2, 10, 18, 26, 3, 11, 19, 27);
    const b1 = i8x16.shuffle(v2, v3, 4, 12, 20, 28, 5, 13, 21, 29, 6, 14, 22, 30, 7, 15, 23, 31);
    const a2 = i8x16.shuffle(v4, v5, 0, 8, 16, 24, 1, 9, 17, 25, 2, 10, 18, 26, 3, 11, 19, 27);
    const b2 = i8x16.shuffle(v4, v5, 4, 12, 20, 28, 5, 13, 21, 29, 6, 14, 22, 30, 7, 15, 23, 31);
    const a3 = i8x16.shuffle(v6, v7, 0, 8, 16, 24, 1, 9, 17, 25, 2, 10, 18, 26, 3, 11, 19, 27);
    const b3 = i8x16.shuffle(v6, v7, 4, 12, 20, 28, 5, 13, 21, 29, 6, 14, 22, 30, 7, 15, 23, 31);

    // Stage 2: merge 4-byte chunks into 8-byte chunks
    const c0 = i8x16.shuffle(a0, a1, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23);
    const c1 = i8x16.shuffle(a0, a1, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31);
    const c2 = i8x16.shuffle(a2, a3, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23);
    const c3 = i8x16.shuffle(a2, a3, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31);

    const d0 = i8x16.shuffle(b0, b1, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23);
    const d1 = i8x16.shuffle(b0, b1, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31);
    const d2 = i8x16.shuffle(b2, b3, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23);
    const d3 = i8x16.shuffle(b2, b3, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31);

    // Stage 3: merge 8-byte chunks into 16-byte stream lanes
    const ui = <usize>i;
    v128.store(dstPtr + ui, i8x16.shuffle(c0, c2, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23));
    v128.store(dstPtr + c + ui, i8x16.shuffle(c0, c2, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31));
    v128.store(dstPtr + c * 2 + ui, i8x16.shuffle(c1, c3, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23));
    v128.store(dstPtr + c * 3 + ui, i8x16.shuffle(c1, c3, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31));
    v128.store(dstPtr + c * 4 + ui, i8x16.shuffle(d0, d2, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23));
    v128.store(dstPtr + c * 5 + ui, i8x16.shuffle(d0, d2, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31));
    v128.store(dstPtr + c * 6 + ui, i8x16.shuffle(d1, d3, 0, 1, 2, 3, 4, 5, 6, 7, 16, 17, 18, 19, 20, 21, 22, 23));
    v128.store(dstPtr + c * 7 + ui, i8x16.shuffle(d1, d3, 8, 9, 10, 11, 12, 13, 14, 15, 24, 25, 26, 27, 28, 29, 30, 31));
    i += 16;
  }

  while (i < count) {
    const p = srcPtr + <usize>(i * 8);
    const ui = <usize>i;
    for (let k: usize = 0; k < 8; k++) {
      store<u8>(dstPtr + c * k + ui, load<u8>(p + k));
    }
    i++;
  }
}

@inline
export function decodeF64ByteStreamSplit(srcPtr: usize, dstPtr: usize, count: i32): void {
  const c = <usize>count;
  let i: i32 = 0;
  const simdLimit = count & ~15;

  while (i < simdLimit) {
    const ui = <usize>i;
    const b0 = v128.load(srcPtr + ui);
    const b1 = v128.load(srcPtr + c + ui);
    const b2 = v128.load(srcPtr + c * 2 + ui);
    const b3 = v128.load(srcPtr + c * 3 + ui);
    const b4 = v128.load(srcPtr + c * 4 + ui);
    const b5 = v128.load(srcPtr + c * 5 + ui);
    const b6 = v128.load(srcPtr + c * 6 + ui);
    const b7 = v128.load(srcPtr + c * 7 + ui);

    // Interleave adjacent byte streams into 16-bit pairs
    const p01Lo = i8x16.shuffle(b0, b1, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23);
    const p01Hi = i8x16.shuffle(b0, b1, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31);
    const p23Lo = i8x16.shuffle(b2, b3, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23);
    const p23Hi = i8x16.shuffle(b2, b3, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31);
    const p45Lo = i8x16.shuffle(b4, b5, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23);
    const p45Hi = i8x16.shuffle(b4, b5, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31);
    const p67Lo = i8x16.shuffle(b6, b7, 0, 16, 1, 17, 2, 18, 3, 19, 4, 20, 5, 21, 6, 22, 7, 23);
    const p67Hi = i8x16.shuffle(b6, b7, 8, 24, 9, 25, 10, 26, 11, 27, 12, 28, 13, 29, 14, 30, 15, 31);

    // Interleave 16-bit pairs into 32-bit halves (low 32 bits and high 32 bits of each f64)
    const q0 = i8x16.shuffle(p01Lo, p23Lo, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23);
    const q1 = i8x16.shuffle(p01Lo, p23Lo, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31);
    const q2 = i8x16.shuffle(p01Hi, p23Hi, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23);
    const q3 = i8x16.shuffle(p01Hi, p23Hi, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31);

    const r0 = i8x16.shuffle(p45Lo, p67Lo, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23);
    const r1 = i8x16.shuffle(p45Lo, p67Lo, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31);
    const r2 = i8x16.shuffle(p45Hi, p67Hi, 0, 1, 16, 17, 2, 3, 18, 19, 4, 5, 20, 21, 6, 7, 22, 23);
    const r3 = i8x16.shuffle(p45Hi, p67Hi, 8, 9, 24, 25, 10, 11, 26, 27, 12, 13, 28, 29, 14, 15, 30, 31);

    // Combine low 32-bit and high 32-bit chunks into 64-bit f64 pairs
    const p = dstPtr + <usize>(i * 8);
    v128.store(p, i8x16.shuffle(q0, r0, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23));
    v128.store(p + 16, i8x16.shuffle(q0, r0, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31));
    v128.store(p + 32, i8x16.shuffle(q1, r1, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23));
    v128.store(p + 48, i8x16.shuffle(q1, r1, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31));
    v128.store(p + 64, i8x16.shuffle(q2, r2, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23));
    v128.store(p + 80, i8x16.shuffle(q2, r2, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31));
    v128.store(p + 96, i8x16.shuffle(q3, r3, 0, 1, 2, 3, 16, 17, 18, 19, 4, 5, 6, 7, 20, 21, 22, 23));
    v128.store(p + 112, i8x16.shuffle(q3, r3, 8, 9, 10, 11, 24, 25, 26, 27, 12, 13, 14, 15, 28, 29, 30, 31));
    i += 16;
  }

  while (i < count) {
    const p = dstPtr + <usize>(i * 8);
    const ui = <usize>i;
    for (let k: usize = 0; k < 8; k++) {
      store<u8>(p + k, load<u8>(srcPtr + c * k + ui));
    }
    i++;
  }
}
