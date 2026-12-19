import { initFieldDescriptors } from "./descriptors";
import { encodePackedBcdU64 } from "./bcd";
import {
  parseIso8583Message,
  evaluateAndBuildResponse,
  parsedMti,
  parsedFieldCount,
  parsedAmountCents,
  parsedStan,
  parsedPanLuhnOk,
  parsedTrack2Match,
  parsedEmvOk,
  parsedErrorCode,
} from "./parser";
import { emvTagCount, emvCidByte, emvDigest } from "./emv";

// Static message buffers (2 KiB request, 1 KiB response)
const REQ_BUF_PTR: usize = memory.data(2048);
const RESP_BUF_PTR: usize = memory.data(1024);

@inline
function fnvMixU64(h: u64, val: u64): u64 {
  h ^= val;
  h *= 1099511628211;
  return h;
}

@inline
function writeBe64(ptr: usize, v: u64): void {
  for (let i: i32 = 7; i >= 0; i--) {
    store<u8>(ptr + <usize>i, <u8>(v & 0xff));
    v >>= 8;
  }
}

@inline
function writeAscii(ptr: usize, len: u32, seed: u32, prefix: u8): void {
  store<u8>(ptr, prefix);
  let s: u32 = seed;
  for (let i: u32 = 1; i < len; i++) {
    s = s * 1664525 + 1013904223;
    store<u8>(ptr + <usize>i, <u8>(0x30 + ((s >> 16) % 10)));
  }
}

/**
 * Generates a Luhn-valid 16-digit PAN in packed BCD (8 bytes) preceded by 1-byte LLVAR len (0x16).
 * If `corruptLuhn` is true, flips the check digit to test fraud/validation rejection.
 */
function writePanLlvar(ptr: usize, seed: u32, corruptLuhn: bool): u32 {
  store<u8>(ptr, 0x16); // 16 digits LLVAR BCD
  let digits = memory.data(16);
  // IIN 4532...
  store<u8>(digits + 0, 4);
  store<u8>(digits + 1, 5);
  store<u8>(digits + 2, 3);
  store<u8>(digits + 3, 2);
  let s: u32 = seed;
  for (let i: u32 = 4; i < 15; i++) {
    s = s * 1664525 + 1013904223;
    store<u8>(digits + <usize>i, <u8>((s >> 16) % 10));
  }
  // Compute Luhn check digit for index 15
  let sum: u32 = 0;
  let dbl: bool = true;
  for (let i: i32 = 14; i >= 0; i--) {
    let d: u32 = <u32>load<u8>(digits + <usize>i);
    if (dbl) {
      d *= 2;
      if (d > 9) d -= 9;
    }
    sum += d;
    dbl = !dbl;
  }
  let check: u8 = <u8>((10 - (sum % 10)) % 10);
  if (corruptLuhn) check = (check + 1) % 10;
  store<u8>(digits + 15, check);

  for (let b: u32 = 0; b < 8; b++) {
    const hi: u8 = load<u8>(digits + <usize>(b * 2));
    const lo: u8 = load<u8>(digits + <usize>(b * 2 + 1));
    store<u8>(ptr + 1 + <usize>b, (hi << 4) | lo);
  }
  return 9;
}

/**
 * Generates a synthetic ISO 8583 message into `REQ_BUF_PTR` covering:
 * - 0100 EMV Chip Auth with secondary bitmap (DE102) & LLLVAR BER-TLV DE55
 * - 0200 Financial Capture with Track-2 & DE48 private payload
 * - 0400 Reversal with DE90 Original Data Elements
 * - 0800 Network Management with DE70
 * - Periodic edge cases (bad Luhn, DE4/EMV 9F02 mismatch, truncated packet)
 */
function buildSyntheticIsoMsg(idx: u32, rng: u64): u32 {
  const kind: u32 = idx % 8;
  const corruptLuhn: bool = (idx % 37) == 5;
  const amountMismatch: bool = (idx % 41) == 7;
  const truncateMsg: bool = (idx % 53) == 11;

  let mti: u64 = 100;
  if (kind == 2 || kind == 3) mti = 200;
  else if (kind == 4) mti = 400;
  else if (kind == 7) mti = 800;

  encodePackedBcdU64(REQ_BUF_PTR, 4, mti);

  let bmLo: u64 = 0;
  let bmHi: u64 = 0;

  if (mti == 800) {
    bmLo |= (<u64>1 << (64 - 1));  // secondary bitmap
    bmLo |= (<u64>1 << (64 - 7));
    bmLo |= (<u64>1 << (64 - 11));
    bmHi |= (<u64>1 << (128 - 70));
  } else {
    bmLo |= (<u64>1 << (64 - 2));  // PAN
    bmLo |= (<u64>1 << (64 - 3));  // Proc code
    bmLo |= (<u64>1 << (64 - 4));  // Amount
    bmLo |= (<u64>1 << (64 - 7));  // Txn datetime
    bmLo |= (<u64>1 << (64 - 11)); // STAN
    bmLo |= (<u64>1 << (64 - 12)); // Local time
    bmLo |= (<u64>1 << (64 - 13)); // Local date
    bmLo |= (<u64>1 << (64 - 14)); // Expiry
    bmLo |= (<u64>1 << (64 - 18)); // MCC
    bmLo |= (<u64>1 << (64 - 22)); // POS entry mode
    bmLo |= (<u64>1 << (64 - 25)); // POS condition
    bmLo |= (<u64>1 << (64 - 32)); // Acquiring ID
    if (kind == 0 || kind == 2) {
      bmLo |= (<u64>1 << (64 - 35)); // Track 2
    }
    bmLo |= (<u64>1 << (64 - 37)); // RRN
    bmLo |= (<u64>1 << (64 - 41)); // Terminal ID
    bmLo |= (<u64>1 << (64 - 42)); // Merchant ID
    bmLo |= (<u64>1 << (64 - 48)); // Additional private LLLVAR
    bmLo |= (<u64>1 << (64 - 49)); // Currency
    if (mti == 100 || mti == 200) {
      bmLo |= (<u64>1 << (64 - 55)); // EMV ICC BER-TLV
    }
    if (mti == 400) {
      bmLo |= (<u64>1 << (64 - 1));
      bmHi |= (<u64>1 << (128 - 90)); // Original data elements
    } else if ((idx & 1) == 0) {
      bmLo |= (<u64>1 << (64 - 1));
      bmHi |= (<u64>1 << (128 - 102)); // Account ID 1
    }
  }

  let pos: u32 = 2;
  writeBe64(REQ_BUF_PTR + <usize>pos, bmLo);
  pos += 8;
  if ((bmLo & (<u64>1 << 63)) != 0) {
    writeBe64(REQ_BUF_PTR + <usize>pos, bmHi);
    pos += 8;
  }

  const seed32: u32 = <u32>(rng ^ (rng >> 32));
  const amountCents: u64 = 150 + (rng % 450000);
  const stan: u64 = 100000 + (<u64>idx % 899999);

  if (mti == 800) {
    encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 10, 1218163000 + <u64>(idx % 59)); pos += 5;
    encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 6, stan); pos += 3;
    encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 3, (idx & 1) == 0 ? 301 : 1); pos += 2;
    return pos;
  }

  // DE2 PAN
  pos += writePanLlvar(REQ_BUF_PTR + <usize>pos, seed32, corruptLuhn);
  // DE3 Proc code
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 6, mti == 400 ? 200000 : 0); pos += 3;
  // DE4 Amount
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 12, amountCents); pos += 6;
  // DE7 Txn DateTime
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 10, 1218163000 + <u64>(idx % 59)); pos += 5;
  // DE11 STAN
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 6, stan); pos += 3;
  // DE12 Local Time
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 6, 163000 + <u64>(idx % 59)); pos += 3;
  // DE13 Local Date
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 4, 1218); pos += 2;
  // DE14 Expiry
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 4, 2812); pos += 2;
  // DE18 MCC
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 4, 5411 + (idx % 5)); pos += 2;
  // DE22 POS Entry Mode (051 = ICC chip)
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 3, 51); pos += 2;
  // DE25 POS Condition
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 2, 0); pos += 1;
  // DE32 Acquiring ID (LLVAR BCD 6 digits)
  store<u8>(REQ_BUF_PTR + <usize>pos, 0x06); pos += 1;
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 6, 400123); pos += 3;

  // DE35 Track 2 (LLVAR BCD 33 nibbles = 17 bytes: 16 PAN + 'D' + 4 exp + 3 svc + 9 disc)
  if ((bmLo & (<u64>1 << (64 - 35))) != 0) {
    store<u8>(REQ_BUF_PTR + <usize>pos, 0x33); pos += 1;
    for (let b: u32 = 0; b < 8; b++) {
      // Copy first 8 bytes of DE2 PAN encoded earlier? Construct deterministically:
      store<u8>(REQ_BUF_PTR + <usize>(pos + b), <u8>(((b & 3) << 4) | ((b + 1) & 3)));
    }
    store<u8>(REQ_BUF_PTR + <usize>(pos + 8), 0xd2); // 'D' separator + '2'
    store<u8>(REQ_BUF_PTR + <usize>(pos + 9), 0x81);
    store<u8>(REQ_BUF_PTR + <usize>(pos + 10), 0x22);
    store<u8>(REQ_BUF_PTR + <usize>(pos + 11), 0x01);
    for (let b: u32 = 12; b < 17; b++) {
      store<u8>(REQ_BUF_PTR + <usize>(pos + b), 0x12);
    }
    pos += 17;
  }

  // DE37 RRN (12 ASCII)
  writeAscii(REQ_BUF_PTR + <usize>pos, 12, seed32, 0x52); pos += 12;
  // DE41 Terminal ID (8 ASCII)
  writeAscii(REQ_BUF_PTR + <usize>pos, 8, seed32 ^ 0x55, 0x54); pos += 8;
  // DE42 Merchant ID (15 ASCII)
  writeAscii(REQ_BUF_PTR + <usize>pos, 15, seed32 ^ 0xaa, 0x4d); pos += 15;
  // DE48 Additional Data LLLVAR ASCII (24 bytes)
  encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 4, 24); pos += 2;
  writeAscii(REQ_BUF_PTR + <usize>pos, 24, seed32 ^ 0x33, 0x50); pos += 24;
  // DE49 Currency (3 ASCII "840")
  store<u8>(REQ_BUF_PTR + <usize>pos + 0, 0x38);
  store<u8>(REQ_BUF_PTR + <usize>pos + 1, 0x34);
  store<u8>(REQ_BUF_PTR + <usize>pos + 2, 0x30);
  pos += 3;

  // DE55 EMV ICC BER-TLV LLLVAR Binary (45 bytes payload)
  if ((bmLo & (<u64>1 << (64 - 55))) != 0) {
    encodePackedBcdU64(REQ_BUF_PTR + <usize>pos, 4, 45); pos += 2;
    const p: usize = REQ_BUF_PTR + <usize>pos;
    // 9F26 08 <8-byte cryptogram>
    store<u8>(p + 0, 0x9f); store<u8>(p + 1, 0x26); store<u8>(p + 2, 0x08);
    writeBe64(p + 3, rng ^ 0xdeadbeefcafebabe);
    // 9F27 01 80 (ARQC) or 00 (AAC on every 29th txn)
    store<u8>(p + 11, 0x9f); store<u8>(p + 12, 0x27); store<u8>(p + 13, 0x01);
    store<u8>(p + 14, (idx % 29) == 0 ? 0x00 : 0x80);
    // 9F36 02 <ATC>
    store<u8>(p + 15, 0x9f); store<u8>(p + 16, 0x36); store<u8>(p + 17, 0x02);
    store<u8>(p + 18, <u8>((idx >> 8) & 0xff)); store<u8>(p + 19, <u8>(idx & 0xff));
    // 9F02 06 <6-byte BCD amount>
    store<u8>(p + 20, 0x9f); store<u8>(p + 21, 0x02); store<u8>(p + 22, 0x06);
    encodePackedBcdU64(p + 23, 12, amountMismatch ? (amountCents + 100) : amountCents);
    // 5F2A 02 08 40
    store<u8>(p + 29, 0x5f); store<u8>(p + 30, 0x2a); store<u8>(p + 31, 0x02);
    store<u8>(p + 32, 0x08); store<u8>(p + 33, 0x40);
    // 95 05 <TVR>
    store<u8>(p + 34, 0x95); store<u8>(p + 35, 0x05);
    store<u8>(p + 36, 0x00); store<u8>(p + 37, 0x00); store<u8>(p + 38, 0x00);
    store<u8>(p + 39, 0x80); store<u8>(p + 40, 0x00);
    // 82 02 1C 00
    store<u8>(p + 41, 0x82); store<u8>(p + 42, 0x02);
    store<u8>(p + 43, 0x1c); store<u8>(p + 44, 0x00);
    pos += 45;
  }

  // DE90 Original Data Elements (42 ASCII)
  if ((bmHi & (<u64>1 << (128 - 90))) != 0) {
    writeAscii(REQ_BUF_PTR + <usize>pos, 42, seed32 ^ 0x90, 0x30); pos += 42;
  }

  // DE102 Account ID 1 (LLVAR ASCII 14 bytes)
  if ((bmHi & (<u64>1 << (128 - 102))) != 0) {
    store<u8>(REQ_BUF_PTR + <usize>pos, 0x14); pos += 1;
    writeAscii(REQ_BUF_PTR + <usize>pos, 14, seed32 ^ 0x102, 0x41); pos += 14;
  }

  if (truncateMsg && pos > 18) {
    pos -= 5;
  }
  return pos;
}

export function benchmark(): u64 {
  initFieldDescriptors();

  let rng: u64 = 0x243f6a8885a308d3;
  let hash: u64 = 14695981039346656037;
  let okCount: u64 = 0;
  let errCount: u64 = 0;
  let approvedCount: u64 = 0;
  let totalAmount: i64 = 0;

  const NUM_TXNS: u32 = 480;

  for (let i: u32 = 0; i < NUM_TXNS; i++) {
    rng += 0x9e3779b97f4a7c15;
    let z: u64 = (rng ^ (rng >> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
    z ^= z >> 31;

    const msgLen: u32 = buildSyntheticIsoMsg(i, z);
    const parsedOk: bool = parseIso8583Message(REQ_BUF_PTR, msgLen);

    if (parsedOk) {
      okCount++;
      if (parsedAmountCents > 0) totalAmount += parsedAmountCents;
    } else {
      errCount++;
    }

    const respLen: u32 = evaluateAndBuildResponse(REQ_BUF_PTR, RESP_BUF_PTR, i + 1000);
    // Check response DE39 == "00" (or verify response frame itself parses cleanly!)
    if (parsedOk) {
      const respOk: bool = parseIso8583Message(RESP_BUF_PTR, respLen);
      hash = fnvMixU64(hash, respOk ? 1 : 0);
    }

    hash = fnvMixU64(hash, <u64>parsedMti);
    hash = fnvMixU64(hash, <u64>parsedFieldCount);
    hash = fnvMixU64(hash, <u64>parsedErrorCode);
    hash = fnvMixU64(hash, <u64>parsedStan);
    hash = fnvMixU64(hash, parsedPanLuhnOk ? 1 : 0);
    hash = fnvMixU64(hash, parsedTrack2Match ? 1 : 0);
    hash = fnvMixU64(hash, parsedEmvOk ? emvDigest : 0);
    hash = fnvMixU64(hash, <u64>emvTagCount);
    hash = fnvMixU64(hash, <u64>emvCidByte);

    for (let j: u32 = 0; j < respLen; j++) {
      hash ^= <u64>load<u8>(RESP_BUF_PTR + <usize>j);
      hash *= 1099511628211;
    }
    if (respLen >= 12 && load<u8>(RESP_BUF_PTR + <usize>(respLen - 2)) == 0x30) {
      approvedCount++;
    }
  }

  hash = fnvMixU64(hash, okCount);
  hash = fnvMixU64(hash, errCount);
  hash = fnvMixU64(hash, approvedCount);
  hash = fnvMixU64(hash, <u64>totalAmount);
  return hash;
}
