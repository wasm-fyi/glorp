// FIPS 180-4 SHA-256 and RFC 8017 MGF1-SHA256 using static linear-memory scratch buffers.

const SHA256_K: usize = memory.data<u32>([
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
  0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
  0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
  0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
  0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
  0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
]);

const SHA_W: usize = memory.data(64 * 4);
const SHA_H: usize = memory.data(8 * 4);
const SHA_TAIL: usize = memory.data(128);
const MGF_IN: usize = memory.data(260);
const MGF_DIGEST: usize = memory.data(32);

@inline
function rotr32(x: u32, n: u32): u32 {
  return (x >>> n) | (x << (32 - n));
}

function sha256Compress(blockPtr: usize): void {
  for (let i: i32 = 0; i < 16; i++) {
    const p = blockPtr + <usize>(i << 2);
    const w: u32 =
      (<u32>load<u8>(p) << 24) |
      (<u32>load<u8>(p + 1) << 16) |
      (<u32>load<u8>(p + 2) << 8) |
      <u32>load<u8>(p + 3);
    store<u32>(SHA_W + <usize>(i << 2), w);
  }
  for (let i: i32 = 16; i < 64; i++) {
    const w15 = load<u32>(SHA_W + <usize>((i - 15) << 2));
    const w2 = load<u32>(SHA_W + <usize>((i - 2) << 2));
    const w16 = load<u32>(SHA_W + <usize>((i - 16) << 2));
    const w7 = load<u32>(SHA_W + <usize>((i - 7) << 2));
    const s0 = rotr32(w15, 7) ^ rotr32(w15, 18) ^ (w15 >>> 3);
    const s1 = rotr32(w2, 17) ^ rotr32(w2, 19) ^ (w2 >>> 10);
    store<u32>(SHA_W + <usize>(i << 2), w16 + s0 + w7 + s1);
  }

  let a = load<u32>(SHA_H + 0);
  let b = load<u32>(SHA_H + 4);
  let c = load<u32>(SHA_H + 8);
  let d = load<u32>(SHA_H + 12);
  let e = load<u32>(SHA_H + 16);
  let f = load<u32>(SHA_H + 20);
  let g = load<u32>(SHA_H + 24);
  let h = load<u32>(SHA_H + 28);

  for (let i: i32 = 0; i < 64; i++) {
    const s1 = rotr32(e, 6) ^ rotr32(e, 11) ^ rotr32(e, 25);
    const ch = (e & f) ^ (~e & g);
    const k = load<u32>(SHA256_K + <usize>(i << 2));
    const wi = load<u32>(SHA_W + <usize>(i << 2));
    const t1 = h + s1 + ch + k + wi;
    const s0 = rotr32(a, 2) ^ rotr32(a, 13) ^ rotr32(a, 22);
    const maj = (a & b) ^ (a & c) ^ (b & c);
    const t2 = s0 + maj;

    h = g;
    g = f;
    f = e;
    e = d + t1;
    d = c;
    c = b;
    b = a;
    a = t1 + t2;
  }

  store<u32>(SHA_H + 0, load<u32>(SHA_H + 0) + a);
  store<u32>(SHA_H + 4, load<u32>(SHA_H + 4) + b);
  store<u32>(SHA_H + 8, load<u32>(SHA_H + 8) + c);
  store<u32>(SHA_H + 12, load<u32>(SHA_H + 12) + d);
  store<u32>(SHA_H + 16, load<u32>(SHA_H + 16) + e);
  store<u32>(SHA_H + 20, load<u32>(SHA_H + 20) + f);
  store<u32>(SHA_H + 24, load<u32>(SHA_H + 24) + g);
  store<u32>(SHA_H + 28, load<u32>(SHA_H + 28) + h);
}

export function sha256(dataPtr: usize, dataLen: i32, outPtr: usize): void {
  store<u32>(SHA_H + 0, 0x6a09e667);
  store<u32>(SHA_H + 4, 0xbb67ae85);
  store<u32>(SHA_H + 8, 0x3c6ef372);
  store<u32>(SHA_H + 12, 0xa54ff53a);
  store<u32>(SHA_H + 16, 0x510e527f);
  store<u32>(SHA_H + 20, 0x9b05688c);
  store<u32>(SHA_H + 24, 0x1f83d9ab);
  store<u32>(SHA_H + 28, 0x5be0cd19);

  let pos: i32 = 0;
  while (pos + 64 <= dataLen) {
    sha256Compress(dataPtr + <usize>pos);
    pos += 64;
  }

  const rem = dataLen - pos;
  for (let i: i32 = 0; i < 128; i++) {
    store<u8>(SHA_TAIL + <usize>i, 0);
  }
  for (let i: i32 = 0; i < rem; i++) {
    store<u8>(SHA_TAIL + <usize>i, load<u8>(dataPtr + <usize>(pos + i)));
  }
  store<u8>(SHA_TAIL + <usize>rem, 0x80);

  const totalLen: i32 = rem >= 56 ? 128 : 64;
  const bitLen: u64 = <u64>dataLen * 8;
  for (let i: i32 = 0; i < 8; i++) {
    store<u8>(SHA_TAIL + <usize>(totalLen - 8 + i), <u8>((bitLen >>> (<u64>(7 - i) * 8)) & 0xff));
  }

  sha256Compress(SHA_TAIL);
  if (totalLen == 128) {
    sha256Compress(SHA_TAIL + 64);
  }

  for (let i: i32 = 0; i < 8; i++) {
    const w = load<u32>(SHA_H + <usize>(i << 2));
    const p = outPtr + <usize>(i << 2);
    store<u8>(p + 0, <u8>((w >>> 24) & 0xff));
    store<u8>(p + 1, <u8>((w >>> 16) & 0xff));
    store<u8>(p + 2, <u8>((w >>> 8) & 0xff));
    store<u8>(p + 3, <u8>(w & 0xff));
  }
}

// RFC 8017 Appendix B.2.1 MGF1 with SHA-256: XORs mask directly into targetBuf[0..maskLen].
export function mgf1Xor(seedPtr: usize, seedLen: i32, targetPtr: usize, maskLen: i32): void {
  for (let i: i32 = 0; i < seedLen; i++) {
    store<u8>(MGF_IN + <usize>i, load<u8>(seedPtr + <usize>i));
  }

  let outPos: i32 = 0;
  let counter: u32 = 0;
  while (outPos < maskLen) {
    store<u8>(MGF_IN + <usize>(seedLen + 0), <u8>((counter >>> 24) & 0xff));
    store<u8>(MGF_IN + <usize>(seedLen + 1), <u8>((counter >>> 16) & 0xff));
    store<u8>(MGF_IN + <usize>(seedLen + 2), <u8>((counter >>> 8) & 0xff));
    store<u8>(MGF_IN + <usize>(seedLen + 3), <u8>(counter & 0xff));

    sha256(MGF_IN, seedLen + 4, MGF_DIGEST);

    let take = maskLen - outPos;
    if (take > 32) take = 32;
    for (let j: i32 = 0; j < take; j++) {
      const idx = targetPtr + <usize>(outPos + j);
      store<u8>(idx, load<u8>(idx) ^ load<u8>(MGF_DIGEST + <usize>j));
    }

    outPos += take;
    counter += 1;
  }
}

// Constant-time byte slice equality: returns 1 if equal, 0 otherwise.
export function ctBytesEq(aPtr: usize, bPtr: usize, len: i32): u32 {
  let diff: u32 = 0;
  for (let i: i32 = 0; i < len; i++) {
    diff |= <u32>(load<u8>(aPtr + <usize>i) ^ load<u8>(bPtr + <usize>i));
  }
  const nonzero = (diff | (0 - diff)) >>> 31;
  return nonzero ^ 1;
}
