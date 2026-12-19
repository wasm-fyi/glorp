import "./abort";
import { computeGhash, ghashInitTable, ghashMulBlock } from "./gf128";

const BUF_AAD: usize = memory.data(1024);
const BUF_CT: usize = memory.data(4096);
const BUF_TAG: usize = memory.data(16);

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  for (let s: u32 = 0; s < 64; s += 8) {
    h ^= (v >> s) & 0xff;
    h *= 1099511628211;
  }
  return h;
}

function hashV128(h: u64, v: v128): u64 {
  v128.store(BUF_TAG, v);
  const lo = load<u64>(BUF_TAG, 0);
  const hi = load<u64>(BUF_TAG, 8);
  h = fnv1aU64(h, lo);
  return fnv1aU64(h, hi);
}

// Verify NIST SP 800-38D / McGrew-Viega GCM GHASH Test Case 2 & 4 vectors
// and algebraic field identities (H * 1 = H, H * X = X * H)
function verifyKat(): u32 {
  // Test 1: NIST GCM Test Case 2 (H = 66e94bd4ef8a2c3b884cfa59ca342b2e)
  // C = 0388dace60b6a392f328c2b971b2fe78, AAD = empty
  // Expected GHASH(H, "", C) = f38cbb1ad69223dcc3457ae5b6b0f885
  const h2 = i64x2(<i64>0x3b2c8aefd44be966, <i64>0x2e2b34ca59fa4c88);
  const c2 = i64x2(<i64>0x92a3b660ceda8803, <i64>0x78feb271b9c228f3);
  v128.store(BUF_CT, c2);
  const tag2 = computeGhash(h2, BUF_AAD, 0, BUF_CT, 16);
  v128.store(BUF_TAG, tag2);
  if (
    load<u64>(BUF_TAG, 0) != 0xdc2392d61abb8cf3 ||
    load<u64>(BUF_TAG, 8) != 0x85f8b0b6e57a45c3
  ) {
    return 0xDEAD0001;
  }

  // Test 2: Identity element in GCM bit-reflected GF(2^128) is 0x80 || 0^120
  const one = i64x2(0x80, 0);
  ghashInitTable(h2);
  const idCheck = ghashMulBlock(one);
  v128.store(BUF_TAG, idCheck);
  v128.store(BUF_CT, h2);
  if (
    load<u64>(BUF_TAG, 0) != load<u64>(BUF_CT, 0) ||
    load<u64>(BUF_TAG, 8) != load<u64>(BUF_CT, 8)
  ) {
    return 0xDEAD0002;
  }

  // Test 3: Commutativity (c2 * h2 == h2 * c2)
  const mulAB = ghashMulBlock(c2);
  ghashInitTable(c2);
  const mulBA = ghashMulBlock(h2);
  v128.store(BUF_TAG, mulAB);
  v128.store(BUF_CT, mulBA);
  if (
    load<u64>(BUF_TAG, 0) != load<u64>(BUF_CT, 0) ||
    load<u64>(BUF_TAG, 8) != load<u64>(BUF_CT, 8)
  ) {
    return 0xDEAD0003;
  }

  // Test 4: NIST GCM Test Case 4 (H = b83b533708bf535d0aa6e52980d53b78, AAD = 20 bytes, C = 60 bytes)
  const h4 = i64x2(<i64>0x5d53bf0837533bb8, <i64>0x783bd58029e5a60a);
  const aad4: StaticArray<u8> = [
    0xfe, 0xed, 0xfa, 0xce, 0xde, 0xad, 0xbe, 0xef,
    0xfe, 0xed, 0xfa, 0xce, 0xde, 0xad, 0xbe, 0xef,
    0xab, 0xad, 0xda, 0xd2
  ];
  for (let i = 0; i < 20; i++) store<u8>(BUF_AAD + <usize>i, unchecked(aad4[i]));
  const ct4: StaticArray<u8> = [
    0x42, 0x83, 0x1e, 0xc2, 0x21, 0x77, 0x74, 0x24,
    0x4b, 0x72, 0x21, 0xb7, 0x84, 0xd0, 0xd4, 0x9c,
    0xe3, 0xaa, 0x21, 0x2f, 0x2c, 0x02, 0xa4, 0xe0,
    0x35, 0xc1, 0x7e, 0x23, 0x29, 0xac, 0xa1, 0x2e,
    0x21, 0xd5, 0x14, 0xb2, 0x54, 0x66, 0x93, 0x1c,
    0x7d, 0x8f, 0x6a, 0x5a, 0xac, 0x84, 0xaa, 0x05,
    0x1b, 0xa3, 0x0b, 0x39, 0x6a, 0x0a, 0xac, 0x97,
    0x3d, 0x58, 0xe0, 0x91
  ];
  for (let i = 0; i < 60; i++) store<u8>(BUF_CT + <usize>i, unchecked(ct4[i]));
  const tag4 = computeGhash(h4, BUF_AAD, 20, BUF_CT, 60);
  v128.store(BUF_TAG, tag4);
  // Expected GHASH(H, A, C) for NIST SP 800-38D TC4: 698e57f70e6ecc7fd9463b7260a9ae5f
  if (
    load<u64>(BUF_TAG, 0) != 0x7fcc6e0ef7578e69 ||
    load<u64>(BUF_TAG, 8) != 0x5faea960723b46d9
  ) {
    return 0xDEAD0004;
  }

  return 0;
}

export function benchmark(): u64 {
  const katErr = verifyKat();
  if (katErr != 0) {
    return <u64>katErr;
  }

  let acc: u64 = 14695981039346656037;
  let rng: u64 = 0x243f6a8885a308d3;

  for (let i: usize = 0; i < 1024; i += 8) {
    rng ^= rng << 13;
    rng ^= rng >> 7;
    rng ^= rng << 17;
    store<u64>(BUF_AAD + i, rng);
  }
  for (let i: usize = 0; i < 4096; i += 8) {
    rng ^= rng << 13;
    rng ^= rng >> 7;
    rng ^= rng << 17;
    store<u64>(BUF_CT + i, rng);
  }

  for (let round: u32 = 0; round < 16; round++) {
    rng ^= rng << 13;
    rng ^= rng >> 7;
    rng ^= rng << 17;
    const hLo = rng;
    rng ^= rng << 13;
    rng ^= rng >> 7;
    rng ^= rng << 17;
    const hHi = rng;
    const hKey = i64x2(<i64>hLo, <i64>hHi);

    const aadLen: u32 = 13 + round * 37;
    const ctLen: u32 = 256 + round * 221;
    const tag = computeGhash(hKey, BUF_AAD, aadLen, BUF_CT, ctLen);
    acc = hashV128(acc, tag);
  }

  return acc;
}
