// RFC 8017 Section 7.1 RSAES-OAEP (SHA-256 + MGF1-SHA256) for 2048-bit RSA.

import { bigintLt, i2osp64, os2ip64, rsaPrivateCRT, rsaPublicExp64 } from "./bigint";
import { BYTES_N, KEY_N, LIMBS_N } from "./keys";
import { ctBytesEq, mgf1Xor, sha256 } from "./sha256";

const HLEN: i32 = 32;
const DB_LEN: i32 = BYTES_N - HLEN - 1; // 223
const MAX_MSG_LEN: i32 = BYTES_N - 2 * HLEN - 2; // 190

const OAEP_EM: usize = memory.data(BYTES_N);
const OAEP_LHASH: usize = memory.data(HLEN);
const OAEP_LIMBS_IN: usize = memory.data(LIMBS_N * 4);
const OAEP_LIMBS_OUT: usize = memory.data(LIMBS_N * 4);

// RSAES-OAEP-ENCRYPT: encrypts msg[0..msgLen] with label[0..labelLen] and 32-byte seed into 256-byte ctOut.
export function oaepEncrypt(
  msgPtr: usize,
  msgLen: i32,
  labelPtr: usize,
  labelLen: i32,
  seedPtr: usize,
  ctOutPtr: usize
): bool {
  if (msgLen < 0 || msgLen > MAX_MSG_LEN) {
    return false;
  }

  // lHash = SHA-256(label)
  sha256(labelPtr, labelLen, OAEP_LHASH);

  // Build EM = 0x00 || seed (32) || DB (223)
  // where DB = lHash (32) || PS (0x00...) || 0x01 || msg
  store<u8>(OAEP_EM, 0x00);

  const seedOff: usize = OAEP_EM + 1;
  const dbOff: usize = OAEP_EM + 1 + <usize>HLEN;

  for (let i: i32 = 0; i < HLEN; i++) {
    store<u8>(seedOff + <usize>i, load<u8>(seedPtr + <usize>i));
    store<u8>(dbOff + <usize>i, load<u8>(OAEP_LHASH + <usize>i));
  }

  const psLen: i32 = DB_LEN - HLEN - 1 - msgLen;
  for (let i: i32 = 0; i < psLen; i++) {
    store<u8>(dbOff + <usize>(HLEN + i), 0x00);
  }
  store<u8>(dbOff + <usize>(HLEN + psLen), 0x01);
  for (let i: i32 = 0; i < msgLen; i++) {
    store<u8>(dbOff + <usize>(HLEN + psLen + 1 + i), load<u8>(msgPtr + <usize>i));
  }

  // maskedDB = DB ^ MGF1(seed, DB_LEN)
  mgf1Xor(seedOff, HLEN, dbOff, DB_LEN);
  // maskedSeed = seed ^ MGF1(maskedDB, HLEN)
  mgf1Xor(dbOff, DB_LEN, seedOff, HLEN);

  // RSAEP: c = m^e mod N
  os2ip64(OAEP_EM, OAEP_LIMBS_IN);
  rsaPublicExp64(OAEP_LIMBS_OUT, OAEP_LIMBS_IN);
  i2osp64(OAEP_LIMBS_OUT, ctOutPtr);
  return true;
}

// Constant-time helper: returns 1 if x == 0, else 0
@inline
function ctIsZeroU32(x: u32): u32 {
  return ((x | (0 - x)) >>> 31) ^ 1;
}

// RSAES-OAEP-DECRYPT: constant-time CRT decryption & EME-OAEP unpadding.
// Returns plaintext length (>= 0) on success, or -1 if ciphertext/padding/label is invalid.
export function oaepDecrypt(
  ctPtr: usize,
  labelPtr: usize,
  labelLen: i32,
  msgOutPtr: usize
): i32 {
  os2ip64(ctPtr, OAEP_LIMBS_IN);
  if (bigintLt(OAEP_LIMBS_IN, KEY_N, LIMBS_N) == 0) {
    return -1;
  }

  // RSADP via constant-time CRT
  rsaPrivateCRT(OAEP_LIMBS_OUT, OAEP_LIMBS_IN);
  i2osp64(OAEP_LIMBS_OUT, OAEP_EM);

  const seedOff: usize = OAEP_EM + 1;
  const dbOff: usize = OAEP_EM + 1 + <usize>HLEN;

  // Recover seed and DB via MGF1-SHA256
  mgf1Xor(dbOff, DB_LEN, seedOff, HLEN);
  mgf1Xor(seedOff, HLEN, dbOff, DB_LEN);

  // Verify leading byte == 0x00 and lHash == SHA256(label) in constant time
  sha256(labelPtr, labelLen, OAEP_LHASH);
  const firstZero: u32 = ctIsZeroU32(<u32>load<u8>(OAEP_EM));
  const lhashOk: u32 = ctBytesEq(dbOff, OAEP_LHASH, HLEN);

  // Constant-time scan of DB[HLEN..DB_LEN] for 0x00* || 0x01 separator
  let lookingForIndex: u32 = 1;
  let foundOne: u32 = 0;
  let invalidByte: u32 = 0;
  let sepIdx: i32 = 0;

  for (let i: i32 = HLEN; i < DB_LEN; i++) {
    const b: u32 = <u32>load<u8>(dbOff + <usize>i);
    const isZero = ctIsZeroU32(b);
    const isOne = ctIsZeroU32(b ^ 1);

    const hitOne = lookingForIndex & isOne;
    const hitBad = lookingForIndex & (isZero ^ 1) & (isOne ^ 1);

    // Record separator index without branch
    const mask: i32 = <i32>(0 - hitOne);
    sepIdx = (i & mask) | (sepIdx & ~mask);
    foundOne |= hitOne;
    invalidByte |= hitBad;
    lookingForIndex &= (hitOne ^ 1);
  }

  const valid: u32 = firstZero & lhashOk & foundOne & (invalidByte ^ 1);
  if (valid == 0) {
    return -1;
  }

  const msgStart: i32 = sepIdx + 1;
  const msgLen: i32 = DB_LEN - msgStart;
  for (let i: i32 = 0; i < msgLen; i++) {
    store<u8>(msgOutPtr + <usize>i, load<u8>(dbOff + <usize>(msgStart + i)));
  }
  return msgLen;
}
