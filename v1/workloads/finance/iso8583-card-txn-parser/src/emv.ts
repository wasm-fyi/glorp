import { parsePackedBcdU64 } from "./bcd";

// Parsed EMV DE55 ICC BER-TLV summary (stored in static scalars)
export let emvTagCount: u32 = 0;
export let emvHasCryptogram: bool = false;   // 9F26
export let emvCidByte: u8 = 0;               // 9F27 (bits 7..6: 00=AAC, 40=TC, 80=ARQC)
export let emvAtc: u16 = 0;                  // 9F36
export let emvAmountAuth: i64 = -1;          // 9F02 (12-digit BCD)
export let emvCurrencyCode: u16 = 0;         // 5F2A
export let emvCountryCode: u16 = 0;          // 9F1A
export let emvTvrMask: u64 = 0;              // 95 (5 bytes packed)
export let emvAip: u16 = 0;                  // 82
export let emvUnpredictable: u32 = 0;        // 9F37
export let emvDigest: u64 = 0;

export function resetEmvState(): void {
  emvTagCount = 0;
  emvHasCryptogram = false;
  emvCidByte = 0;
  emvAtc = 0;
  emvAmountAuth = -1;
  emvCurrencyCode = 0;
  emvCountryCode = 0;
  emvTvrMask = 0;
  emvAip = 0;
  emvUnpredictable = 0;
  emvDigest = 0;
}

/**
 * Decodes DE55 BER-TLV EMV chip payload at [ptr, ptr + len).
 * Supports multi-byte tags (low 5 bits == 0x1F) and multi-byte BER lengths (0x81 / 0x82).
 * Returns true if structurally valid BER-TLV, false if truncated or malformed.
 */
export function parseEmvDe55(ptr: usize, len: u32): bool {
  emvTagCount = 0;
  emvHasCryptogram = false;
  emvCidByte = 0;
  emvAtc = 0;
  emvAmountAuth = -1;
  emvCurrencyCode = 0;
  emvCountryCode = 0;
  emvTvrMask = 0;
  emvAip = 0;
  emvUnpredictable = 0;
  let digest: u64 = 14695981039346656037;

  let pos: u32 = 0;
  while (pos < len) {
    const b0: u8 = load<u8>(ptr + <usize>pos);
    // Skip 0x00 / 0xFF padding bytes between TLVs per EMV Book 3
    if (b0 == 0x00 || b0 == 0xff) {
      pos++;
      continue;
    }

    let tag: u32 = <u32>b0;
    pos++;
    if ((b0 & 0x1f) == 0x1f) {
      let extraBytes: u32 = 0;
      while (true) {
        if (pos >= len || extraBytes >= 3) return false;
        const bn: u8 = load<u8>(ptr + <usize>pos);
        pos++;
        tag = (tag << 8) | <u32>bn;
        extraBytes++;
        if ((bn & 0x80) == 0) break;
      }
    }

    if (pos >= len) return false;
    const lenByte: u32 = <u32>load<u8>(ptr + <usize>pos);
    pos++;

    let valLen: u32 = 0;
    if ((lenByte & 0x80) == 0) {
      valLen = lenByte;
    } else {
      const numLenBytes: u32 = lenByte & 0x7f;
      if (numLenBytes == 0 || numLenBytes > 2 || pos + numLenBytes > len) {
        return false;
      }
      for (let i: u32 = 0; i < numLenBytes; i++) {
        valLen = (valLen << 8) | <u32>load<u8>(ptr + <usize>pos);
        pos++;
      }
    }

    if (pos + valLen > len) return false;
    const valPtr: usize = ptr + <usize>pos;
    emvTagCount++;

    digest ^= <u64>tag;
    digest *= 1099511628211;
    digest ^= <u64>valLen;
    digest *= 1099511628211;
    for (let i: u32 = 0; i < valLen; i++) {
      digest ^= <u64>load<u8>(valPtr + <usize>i);
      digest *= 1099511628211;
    }

    if (tag == 0x9f26 && valLen == 8) {
      emvHasCryptogram = true;
    } else if (tag == 0x9f27 && valLen == 1) {
      emvCidByte = load<u8>(valPtr);
    } else if (tag == 0x9f36 && valLen == 2) {
      emvAtc = (<u16>load<u8>(valPtr) << 8) | <u16>load<u8>(valPtr + 1);
    } else if (tag == 0x9f02 && valLen == 6) {
      emvAmountAuth = parsePackedBcdU64(valPtr, 12);
    } else if (tag == 0x5f2a && valLen == 2) {
      emvCurrencyCode = (<u16>load<u8>(valPtr) << 8) | <u16>load<u8>(valPtr + 1);
    } else if (tag == 0x9f1a && valLen == 2) {
      emvCountryCode = (<u16>load<u8>(valPtr) << 8) | <u16>load<u8>(valPtr + 1);
    } else if (tag == 0x95 && valLen == 5) {
      let tvr: u64 = 0;
      for (let i: u32 = 0; i < 5; i++) {
        tvr = (tvr << 8) | <u64>load<u8>(valPtr + <usize>i);
      }
      emvTvrMask = tvr;
    } else if (tag == 0x82 && valLen == 2) {
      emvAip = (<u16>load<u8>(valPtr) << 8) | <u16>load<u8>(valPtr + 1);
    } else if (tag == 0x9f37 && valLen == 4) {
      emvUnpredictable =
        (<u32>load<u8>(valPtr) << 24) |
        (<u32>load<u8>(valPtr + 1) << 16) |
        (<u32>load<u8>(valPtr + 2) << 8) |
        <u32>load<u8>(valPtr + 3);
    }

    pos += valLen;
  }

  emvDigest = digest;
  return true;
}
