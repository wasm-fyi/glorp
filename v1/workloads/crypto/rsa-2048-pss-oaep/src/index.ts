import { BYTES_N, GOLDEN_OAEP_CT0_SHA256, GOLDEN_PSS_SIG0_SHA256 } from "./keys";
import { oaepDecrypt, oaepEncrypt } from "./oaep";
import { pssSign, pssVerify } from "./pss";
import { ctBytesEq, sha256 } from "./sha256";

// Static benchmark I/O buffers (zero runtime allocations)
const BUF_MSG: usize = memory.data(256);
const BUF_DEC: usize = memory.data(256);
const BUF_LBL: usize = memory.data(64);
const BUF_SEED: usize = memory.data(32);
const BUF_CT: usize = memory.data(BYTES_N);
const BUF_SIG: usize = memory.data(BYTES_N);
const BUF_HASH: usize = memory.data(32);

// Golden vector byte literals (matching independent Python/OpenSSL verification)
const VEC_OAEP_MSG: usize = memory.data<u8>([
  0x67, 0x6c, 0x6f, 0x72, 0x70, 0x2d, 0x72, 0x73, 0x61, 0x32, 0x30, 0x34, 0x38, 0x2d, 0x6f, 0x61,
  0x65, 0x70, 0x2d, 0x72, 0x66, 0x63, 0x38, 0x30, 0x31, 0x37, 0x2d, 0x76, 0x65, 0x63, 0x74, 0x6f,
  0x72,
]); // "glorp-rsa2048-oaep-rfc8017-vector" (33 bytes)

const VEC_OAEP_LBL: usize = memory.data<u8>([
  0x67, 0x6c, 0x6f, 0x72, 0x70, 0x2d, 0x6c, 0x61, 0x62, 0x65, 0x6c,
]); // "glorp-label" (11 bytes)

const VEC_OAEP_SEED_IN: usize = memory.data<u8>([
  0x67, 0x6c, 0x6f, 0x72, 0x70, 0x2d, 0x6f, 0x61, 0x65, 0x70, 0x2d, 0x73, 0x65, 0x65, 0x64, 0x2d,
  0x30,
]); // "glorp-oaep-seed-0" (17 bytes)

const VEC_PSS_MSG: usize = memory.data<u8>([
  0x67, 0x6c, 0x6f, 0x72, 0x70, 0x2d, 0x72, 0x73, 0x61, 0x32, 0x30, 0x34, 0x38, 0x2d, 0x70, 0x73,
  0x73, 0x2d, 0x72, 0x66, 0x63, 0x38, 0x30, 0x31, 0x37, 0x2d, 0x76, 0x65, 0x63, 0x74, 0x6f, 0x72,
]); // "glorp-rsa2048-pss-rfc8017-vector" (32 bytes)

const VEC_PSS_SALT_IN: usize = memory.data<u8>([
  0x67, 0x6c, 0x6f, 0x72, 0x70, 0x2d, 0x70, 0x73, 0x73, 0x2d, 0x73, 0x61, 0x6c, 0x74, 0x2d, 0x30,
]); // "glorp-pss-salt-0" (16 bytes)

@inline
function mix64(h: u64, x: u64): u64 {
  h ^= x;
  h *= 0x100000001b3;
  h ^= h >>> 33;
  h *= 0xff51afd7ed558ccd;
  h ^= h >>> 33;
  return h;
}

function foldBuf(h: u64, ptr: usize, len: i32): u64 {
  let pos: i32 = 0;
  while (pos + 8 <= len) {
    const v: u64 =
      <u64>load<u8>(ptr + <usize>(pos + 0)) |
      (<u64>load<u8>(ptr + <usize>(pos + 1)) << 8) |
      (<u64>load<u8>(ptr + <usize>(pos + 2)) << 16) |
      (<u64>load<u8>(ptr + <usize>(pos + 3)) << 24) |
      (<u64>load<u8>(ptr + <usize>(pos + 4)) << 32) |
      (<u64>load<u8>(ptr + <usize>(pos + 5)) << 40) |
      (<u64>load<u8>(ptr + <usize>(pos + 6)) << 48) |
      (<u64>load<u8>(ptr + <usize>(pos + 7)) << 56);
    h = mix64(h, v);
    pos += 8;
  }
  while (pos < len) {
    h = mix64(h, <u64>load<u8>(ptr + <usize>pos));
    pos += 1;
  }
  return h;
}

function fillPseudoRandom(dst: usize, len: i32, seed: u64): void {
  let s = seed;
  for (let i: i32 = 0; i < len; i++) {
    s ^= s << 13;
    s ^= s >>> 7;
    s ^= s << 17;
    store<u8>(dst + <usize>i, <u8>((s >>> 24) & 0xff));
  }
}

export function benchmark(): u64 {
  let digest: u64 = 0xcbf29ce484222325;

  // Phase 1: Golden RFC 8017 OAEP vector verification (matches independent Python/OpenSSL hash)
  sha256(VEC_OAEP_SEED_IN, 17, BUF_SEED);
  if (!oaepEncrypt(VEC_OAEP_MSG, 33, VEC_OAEP_LBL, 11, BUF_SEED, BUF_CT)) {
    return 0xdead000100000000;
  }
  sha256(BUF_CT, BYTES_N, BUF_HASH);
  if (ctBytesEq(BUF_HASH, GOLDEN_OAEP_CT0_SHA256, 32) == 0) {
    return 0xdead000200000000;
  }
  const dec0Len = oaepDecrypt(BUF_CT, VEC_OAEP_LBL, 11, BUF_DEC);
  if (dec0Len != 33 || ctBytesEq(BUF_DEC, VEC_OAEP_MSG, 33) == 0) {
    return 0xdead000300000000 | <u64>(dec0Len & 0xffff);
  }
  digest = foldBuf(digest, BUF_HASH, 32);

  // Phase 2: Golden RFC 8017 PSS vector verification (matches independent Python/OpenSSL hash)
  sha256(VEC_PSS_SALT_IN, 16, BUF_SEED);
  pssSign(VEC_PSS_MSG, 32, BUF_SEED, BUF_SIG);
  sha256(BUF_SIG, BYTES_N, BUF_HASH);
  if (ctBytesEq(BUF_HASH, GOLDEN_PSS_SIG0_SHA256, 32) == 0) {
    return 0xdead000400000000;
  }
  if (!pssVerify(VEC_PSS_MSG, 32, BUF_SIG)) {
    return 0xdead000500000000;
  }
  digest = foldBuf(digest, BUF_HASH, 32);

  // Phase 3: Multi-payload RSA-2048 OAEP encrypt / CRT-decrypt / tamper-rejection suite
  const oaepLengths: StaticArray<i32> = [32, 96, 176];
  for (let t: i32 = 0; t < 3; t++) {
    const mLen = unchecked(oaepLengths[t]);
    const lLen: i32 = t == 0 ? 0 : 16 * t;
    fillPseudoRandom(BUF_MSG, mLen, 0x517cc1b727220a95 ^ (<u64>t * 0x9e3779b97f4a7c15));
    fillPseudoRandom(BUF_LBL, lLen, 0xd1b54a32d192ed03 ^ (<u64>t * 0xbf58476d1ce4e5b9));
    fillPseudoRandom(BUF_SEED, 32, 0x94d049bb133111eb ^ (<u64>t * 0x2545f4914f6cdd1d));

    if (!oaepEncrypt(BUF_MSG, mLen, BUF_LBL, lLen, BUF_SEED, BUF_CT)) {
      return 0xdead001000000000 | <u64>t;
    }

    const gotLen = oaepDecrypt(BUF_CT, BUF_LBL, lLen, BUF_DEC);
    if (gotLen != mLen || ctBytesEq(BUF_DEC, BUF_MSG, mLen) == 0) {
      return 0xdead001100000000 | <u64>t;
    }

    digest = foldBuf(digest, BUF_CT, BYTES_N);

    // Tampered ciphertext byte MUST fail constant-time OAEP unpadding
    store<u8>(BUF_CT + <usize>(120 + t * 17), load<u8>(BUF_CT + <usize>(120 + t * 17)) ^ 0x04);
    if (oaepDecrypt(BUF_CT, BUF_LBL, lLen, BUF_DEC) != -1) {
      return 0xdead001200000000 | <u64>t;
    }
  }

  // Phase 4: Multi-payload RSA-2048 PSS CRT-sign / verify / tamper-rejection suite
  const pssLengths: StaticArray<i32> = [48, 128, 224];
  for (let t: i32 = 0; t < 3; t++) {
    const mLen = unchecked(pssLengths[t]);
    fillPseudoRandom(BUF_MSG, mLen, 0x3c6ef372fe94f82b ^ (<u64>t * 0x9e3779b97f4a7c15));
    fillPseudoRandom(BUF_SEED, 32, 0xa54ff53a5f1d36f1 ^ (<u64>t * 0xbf58476d1ce4e5b9));

    pssSign(BUF_MSG, mLen, BUF_SEED, BUF_SIG);

    if (!pssVerify(BUF_MSG, mLen, BUF_SIG)) {
      return 0xdead002000000000 | <u64>t;
    }

    digest = foldBuf(digest, BUF_SIG, BYTES_N);

    // Tampered message byte MUST fail PSS verification
    store<u8>(BUF_MSG + <usize>(t * 11), load<u8>(BUF_MSG + <usize>(t * 11)) ^ 0x01);
    if (pssVerify(BUF_MSG, mLen, BUF_SIG)) {
      return 0xdead002100000000 | <u64>t;
    }
    store<u8>(BUF_MSG + <usize>(t * 11), load<u8>(BUF_MSG + <usize>(t * 11)) ^ 0x01);

    // Tampered signature byte MUST fail PSS verification
    store<u8>(BUF_SIG + <usize>(200 - t * 13), load<u8>(BUF_SIG + <usize>(200 - t * 13)) ^ 0x80);
    if (pssVerify(BUF_MSG, mLen, BUF_SIG)) {
      return 0xdead002200000000 | <u64>t;
    }
  }

  return digest;
}
