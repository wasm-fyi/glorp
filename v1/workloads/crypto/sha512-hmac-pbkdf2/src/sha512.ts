// FIPS 180-4 SHA-512 round constants K[0..79]
const K512: usize = memory.data<u64>([
  0x428a2f98d728ae22, 0x7137449123ef65cd, 0xb5c0fbcfec4d3b2f, 0xe9b5dba58189dbbc,
  0x3956c25bf348b538, 0x59f111f1b605d019, 0x923f82a4af194f9b, 0xab1c5ed5da6d8118,
  0xd807aa98a3030242, 0x12835b0145706fbe, 0x243185be4ee4b28c, 0x550c7dc3d5ffb4e2,
  0x72be5d74f27b896f, 0x80deb1fe3b1696b1, 0x9bdc06a725c71235, 0xc19bf174cf692694,
  0xe49b69c19ef14ad2, 0xefbe4786384f25e3, 0x0fc19dc68b8cd5b5, 0x240ca1cc77ac9c65,
  0x2de92c6f592b0275, 0x4a7484aa6ea6e483, 0x5cb0a9dcbd41fbd4, 0x76f988da831153b5,
  0x983e5152ee66dfab, 0xa831c66d2db43210, 0xb00327c898fb213f, 0xbf597fc7beef0ee4,
  0xc6e00bf33da88fc2, 0xd5a79147930aa725, 0x06ca6351e003826f, 0x142929670a0e6e70,
  0x27b70a8546d22ffc, 0x2e1b21385c26c926, 0x4d2c6dfc5ac42aed, 0x53380d139d95b3df,
  0x650a73548baf63de, 0x766a0abb3c77b2a8, 0x81c2c92e47edaee6, 0x92722c851482353b,
  0xa2bfe8a14cf10364, 0xa81a664bbc423001, 0xc24b8b70d0f89791, 0xc76c51a30654be30,
  0xd192e819d6ef5218, 0xd69906245565a910, 0xf40e35855771202a, 0x106aa07032bbd1b8,
  0x19a4c116b8d2d0c8, 0x1e376c085141ab53, 0x2748774cdf8eeb99, 0x34b0bcb5e19b48a8,
  0x391c0cb3c5c95a63, 0x4ed8aa4ae3418acb, 0x5b9cca4f7763e373, 0x682e6ff3d6b2b8a3,
  0x748f82ee5defb2fc, 0x78a5636f43172f60, 0x84c87814a1f0ab72, 0x8cc702081a6439ec,
  0x90befffa23631e28, 0xa4506cebde82bde9, 0xbef9a3f7b2c67915, 0xc67178f2e372532b,
  0xca273eceea26619c, 0xd186b8c721c0c207, 0xeada7dd6cde0eb1e, 0xf57d4f7fee6ed178,
  0x06f067aa72176fba, 0x0a637dc5a2c898a6, 0x113f9804bef90dae, 0x1b710b35131c471b,
  0x28db77f523047d84, 0x32caab7b40c72493, 0x3c9ebe0a15c9bebc, 0x431d67c49c100d4c,
  0x4cc5d4becb3e42b6, 0x597f299cfc657e2a, 0x5fcb6fab3ad6faec, 0x6c44198c4a475817,
]);

const IV512: usize = memory.data<u64>([
  0x6a09e667f3bcc908,
  0xbb67ae8584caa73b,
  0x3c6ef372fe94f82b,
  0xa54ff53a5f1d36f1,
  0x510e527fade682d1,
  0x9b05688c2b3e6c1f,
  0x1f83d9abfb41bd6b,
  0x5be0cd19137e2179,
]);

// Context layout: state[8] (64B) + totalLo (u64) + totalHi (u64) + bufLen (u32) + buf[128]
// Using static buffers for zero-import, zero-allocation deterministic execution.
export const SHA512_CTX_SIZE: i32 = 64 + 16 + 8 + 128; // 216 bytes
const W_PTR: usize = memory.data(80 * 8);
const ONE_SHOT_CTX: usize = memory.data(216);

@inline
function rotr64(x: u64, n: u32): u64 {
  return (x >>> n) | (x << (64 - n));
}

@inline
function loadBE64(ptr: usize): u64 {
  return (
    (<u64>load<u8>(ptr + 0) << 56) |
    (<u64>load<u8>(ptr + 1) << 48) |
    (<u64>load<u8>(ptr + 2) << 40) |
    (<u64>load<u8>(ptr + 3) << 32) |
    (<u64>load<u8>(ptr + 4) << 24) |
    (<u64>load<u8>(ptr + 5) << 16) |
    (<u64>load<u8>(ptr + 6) << 8) |
    <u64>load<u8>(ptr + 7)
  );
}

@inline
function storeBE64(ptr: usize, v: u64): void {
  store<u8>(ptr + 0, <u8>((v >>> 56) & 0xff));
  store<u8>(ptr + 1, <u8>((v >>> 48) & 0xff));
  store<u8>(ptr + 2, <u8>((v >>> 40) & 0xff));
  store<u8>(ptr + 3, <u8>((v >>> 32) & 0xff));
  store<u8>(ptr + 4, <u8>((v >>> 24) & 0xff));
  store<u8>(ptr + 5, <u8>((v >>> 16) & 0xff));
  store<u8>(ptr + 6, <u8>((v >>> 8) & 0xff));
  store<u8>(ptr + 7, <u8>(v & 0xff));
}

export function sha512Compress(statePtr: usize, blockPtr: usize): void {
  for (let i: i32 = 0; i < 16; i++) {
    store<u64>(W_PTR + <usize>(i << 3), loadBE64(blockPtr + <usize>(i << 3)));
  }
  for (let i: i32 = 16; i < 80; i++) {
    const w15 = load<u64>(W_PTR + <usize>((i - 15) << 3));
    const w2 = load<u64>(W_PTR + <usize>((i - 2) << 3));
    const w16 = load<u64>(W_PTR + <usize>((i - 16) << 3));
    const w7 = load<u64>(W_PTR + <usize>((i - 7) << 3));
    const s0 = rotr64(w15, 1) ^ rotr64(w15, 8) ^ (w15 >>> 7);
    const s1 = rotr64(w2, 19) ^ rotr64(w2, 61) ^ (w2 >>> 6);
    store<u64>(W_PTR + <usize>(i << 3), w16 + s0 + w7 + s1);
  }

  let a = load<u64>(statePtr + 0);
  let b = load<u64>(statePtr + 8);
  let c = load<u64>(statePtr + 16);
  let d = load<u64>(statePtr + 24);
  let e = load<u64>(statePtr + 32);
  let f = load<u64>(statePtr + 40);
  let g = load<u64>(statePtr + 48);
  let h = load<u64>(statePtr + 56);

  for (let i: i32 = 0; i < 80; i++) {
    const S1 = rotr64(e, 14) ^ rotr64(e, 18) ^ rotr64(e, 41);
    const ch = (e & f) ^ (~e & g);
    const temp1 = h + S1 + ch + load<u64>(K512 + <usize>(i << 3)) + load<u64>(W_PTR + <usize>(i << 3));
    const S0 = rotr64(a, 28) ^ rotr64(a, 34) ^ rotr64(a, 39);
    const maj = (a & b) ^ (a & c) ^ (b & c);
    const temp2 = S0 + maj;

    h = g;
    g = f;
    f = e;
    e = d + temp1;
    d = c;
    c = b;
    b = a;
    a = temp1 + temp2;
  }

  store<u64>(statePtr + 0, load<u64>(statePtr + 0) + a);
  store<u64>(statePtr + 8, load<u64>(statePtr + 8) + b);
  store<u64>(statePtr + 16, load<u64>(statePtr + 16) + c);
  store<u64>(statePtr + 24, load<u64>(statePtr + 24) + d);
  store<u64>(statePtr + 32, load<u64>(statePtr + 32) + e);
  store<u64>(statePtr + 40, load<u64>(statePtr + 40) + f);
  store<u64>(statePtr + 48, load<u64>(statePtr + 48) + g);
  store<u64>(statePtr + 56, load<u64>(statePtr + 56) + h);
}

export function sha512Init(ctx: usize): void {
  for (let i: i32 = 0; i < 8; i++) {
    store<u64>(ctx + <usize>(i << 3), load<u64>(IV512 + <usize>(i << 3)));
  }
  store<u64>(ctx + 64, 0); // totalLo
  store<u64>(ctx + 72, 0); // totalHi
  store<u32>(ctx + 80, 0); // bufLen
}

export function sha512CopyState(dstCtx: usize, srcCtx: usize): void {
  for (let i: i32 = 0; i < 8; i++) {
    store<u64>(dstCtx + <usize>(i << 3), load<u64>(srcCtx + <usize>(i << 3)));
  }
  store<u64>(dstCtx + 64, load<u64>(srcCtx + 64));
  store<u64>(dstCtx + 72, load<u64>(srcCtx + 72));
  store<u32>(dstCtx + 80, load<u32>(srcCtx + 80));
}

export function sha512Update(ctx: usize, data: usize, len: i32): void {
  if (len <= 0) return;

  const prevLo = load<u64>(ctx + 64);
  const newLo = prevLo + <u64>len;
  store<u64>(ctx + 64, newLo);
  if (newLo < prevLo) {
    store<u64>(ctx + 72, load<u64>(ctx + 72) + 1);
  }

  let bufLen = <i32>load<u32>(ctx + 80);
  const bufPtr = ctx + 88;
  let off: i32 = 0;

  if (bufLen > 0) {
    const space = 128 - bufLen;
    if (len < space) {
      for (let i: i32 = 0; i < len; i++) {
        store<u8>(bufPtr + <usize>(bufLen + i), load<u8>(data + <usize>i));
      }
      store<u32>(ctx + 80, <u32>(bufLen + len));
      return;
    }
    for (let i: i32 = 0; i < space; i++) {
      store<u8>(bufPtr + <usize>(bufLen + i), load<u8>(data + <usize>i));
    }
    sha512Compress(ctx, bufPtr);
    bufLen = 0;
    off = space;
  }

  while (off + 128 <= len) {
    sha512Compress(ctx, data + <usize>off);
    off += 128;
  }

  const rem = len - off;
  for (let i: i32 = 0; i < rem; i++) {
    store<u8>(bufPtr + <usize>i, load<u8>(data + <usize>(off + i)));
  }
  store<u32>(ctx + 80, <u32>rem);
}

export function sha512Final(ctx: usize, out: usize): void {
  let bufLen = <i32>load<u32>(ctx + 80);
  const bufPtr = ctx + 88;

  store<u8>(bufPtr + <usize>bufLen, 0x80);
  bufLen += 1;

  if (bufLen > 112) {
    for (let i: i32 = bufLen; i < 128; i++) {
      store<u8>(bufPtr + <usize>i, 0);
    }
    sha512Compress(ctx, bufPtr);
    bufLen = 0;
  }

  for (let i: i32 = bufLen; i < 112; i++) {
    store<u8>(bufPtr + <usize>i, 0);
  }

  const totalLo = load<u64>(ctx + 64);
  const totalHi = load<u64>(ctx + 72);
  const bitLo = totalLo << 3;
  const bitHi = (totalHi << 3) | (totalLo >>> 61);
  storeBE64(bufPtr + 112, bitHi);
  storeBE64(bufPtr + 120, bitLo);

  sha512Compress(ctx, bufPtr);

  for (let i: i32 = 0; i < 8; i++) {
    storeBE64(out + <usize>(i << 3), load<u64>(ctx + <usize>(i << 3)));
  }
}

export function sha512(data: usize, len: i32, out: usize): void {
  sha512Init(ONE_SHOT_CTX);
  sha512Update(ONE_SHOT_CTX, data, len);
  sha512Final(ONE_SHOT_CTX, out);
}
