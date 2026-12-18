// RFC 8017 Section 8.1 RSASSA-PSS (SHA-256 + MGF1-SHA256, sLen = 32) for 2048-bit RSA.

import { bigintLt, i2osp64, os2ip64, rsaPrivateCRT, rsaPublicExp64 } from "./bigint";
import { BYTES_N, KEY_N, LIMBS_N } from "./keys";
import { ctBytesEq, mgf1Xor, sha256 } from "./sha256";

const HLEN: i32 = 32;
const SLEN: i32 = 32;
const DB_LEN: i32 = BYTES_N - HLEN - 1; // 223
const PS_LEN: i32 = DB_LEN - SLEN - 1; // 190

const PSS_EM: usize = memory.data(BYTES_N);
const PSS_MPRIME: usize = memory.data(8 + HLEN + SLEN); // 72 bytes
const PSS_HCHECK: usize = memory.data(HLEN);
const PSS_LIMBS_IN: usize = memory.data(LIMBS_N * 4);
const PSS_LIMBS_OUT: usize = memory.data(LIMBS_N * 4);

// RSASSA-PSS-SIGN: encodes message with 32-byte salt and signs via constant-time RSA-2048 CRT.
export function pssSign(
  msgPtr: usize,
  msgLen: i32,
  saltPtr: usize,
  sigOutPtr: usize
): void {
  // M' = 0x00^8 || SHA-256(msg) || salt
  for (let i: i32 = 0; i < 8; i++) {
    store<u8>(PSS_MPRIME + <usize>i, 0x00);
  }
  sha256(msgPtr, msgLen, PSS_MPRIME + 8);
  for (let i: i32 = 0; i < SLEN; i++) {
    store<u8>(PSS_MPRIME + <usize>(8 + HLEN + i), load<u8>(saltPtr + <usize>i));
  }

  // H = SHA-256(M'), placed at EM[DB_LEN..DB_LEN+HLEN]
  const hOff: usize = PSS_EM + <usize>DB_LEN;
  sha256(PSS_MPRIME, 8 + HLEN + SLEN, hOff);

  // DB = 0x00^PS_LEN || 0x01 || salt
  for (let i: i32 = 0; i < PS_LEN; i++) {
    store<u8>(PSS_EM + <usize>i, 0x00);
  }
  store<u8>(PSS_EM + <usize>PS_LEN, 0x01);
  for (let i: i32 = 0; i < SLEN; i++) {
    store<u8>(PSS_EM + <usize>(PS_LEN + 1 + i), load<u8>(saltPtr + <usize>i));
  }

  // maskedDB = DB ^ MGF1(H, DB_LEN); clear top bit (emBits = 2047)
  mgf1Xor(hOff, HLEN, PSS_EM, DB_LEN);
  store<u8>(PSS_EM, load<u8>(PSS_EM) & 0x7f);
  store<u8>(PSS_EM + <usize>(BYTES_N - 1), 0xbc);

  // RSASP1 via constant-time CRT
  os2ip64(PSS_EM, PSS_LIMBS_IN);
  rsaPrivateCRT(PSS_LIMBS_OUT, PSS_LIMBS_IN);
  i2osp64(PSS_LIMBS_OUT, sigOutPtr);
}

// RSASSA-PSS-VERIFY: verifies 256-byte signature against msg[0..msgLen].
export function pssVerify(msgPtr: usize, msgLen: i32, sigPtr: usize): bool {
  os2ip64(sigPtr, PSS_LIMBS_IN);
  if (bigintLt(PSS_LIMBS_IN, KEY_N, LIMBS_N) == 0) {
    return false;
  }

  // RSAVP1: m = s^e mod N
  rsaPublicExp64(PSS_LIMBS_OUT, PSS_LIMBS_IN);
  i2osp64(PSS_LIMBS_OUT, PSS_EM);

  // Trailing byte must be 0xbc and top bit of EM[0] must be 0
  if (load<u8>(PSS_EM + <usize>(BYTES_N - 1)) != 0xbc) {
    return false;
  }
  if ((load<u8>(PSS_EM) & 0x80) != 0) {
    return false;
  }

  const hOff: usize = PSS_EM + <usize>DB_LEN;
  // Unmask DB
  mgf1Xor(hOff, HLEN, PSS_EM, DB_LEN);
  store<u8>(PSS_EM, load<u8>(PSS_EM) & 0x7f);

  // Constant-time verify PS == 0x00^PS_LEN and separator == 0x01
  let bad: u32 = 0;
  for (let i: i32 = 0; i < PS_LEN; i++) {
    bad |= <u32>load<u8>(PSS_EM + <usize>i);
  }
  bad |= <u32>(load<u8>(PSS_EM + <usize>PS_LEN) ^ 0x01);
  if (bad != 0) {
    return false;
  }

  // Rebuild M' = 0x00^8 || SHA-256(msg) || extracted_salt
  for (let i: i32 = 0; i < 8; i++) {
    store<u8>(PSS_MPRIME + <usize>i, 0x00);
  }
  sha256(msgPtr, msgLen, PSS_MPRIME + 8);
  for (let i: i32 = 0; i < SLEN; i++) {
    store<u8>(PSS_MPRIME + <usize>(8 + HLEN + i), load<u8>(PSS_EM + <usize>(PS_LEN + 1 + i)));
  }

  sha256(PSS_MPRIME, 8 + HLEN + SLEN, PSS_HCHECK);
  return ctBytesEq(PSS_HCHECK, hOff, HLEN) == 1;
}
