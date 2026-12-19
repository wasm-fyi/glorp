import "./abort";
import {
  ALPHABET,
  MAX_TEXT,
  textBuf,
  buildAndAnalyzeEertree,
  verifyPalindromeSimd,
  getNodeLen,
  getNodeEndPos,
} from "./eertree";

@inline
function mix64(h: u64, v: u64): u64 {
  h ^= v;
  h *= 1099511628211;
  return h;
}

function generateCorpus(kind: i32): i32 {
  let rng: u32 = 0xCAFEBABE ^ (<u32>kind * 0x9E3779B9);
  if (kind == 0) {
    // Low-alphabet quasi-periodic string (high palindrome density)
    for (let i: i32 = 0; i < MAX_TEXT; i++) {
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      const ch = <u8>((i % 3 == 0 ? (i >> 2) : (rng >> 3)) & 3);
      unchecked((textBuf[i] = ch));
    }
  } else if (kind == 1) {
    // Mirrored nested blocks + random noise
    for (let i: i32 = 0; i < MAX_TEXT; i++) {
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      const block = i & 63;
      const sym = block < 32 ? block : 63 - block;
      const val = (i % 29 == 0) ? <u8>(rng % <u32>ALPHABET) : <u8>(sym % ALPHABET);
      unchecked((textBuf[i] = val));
    }
  } else if (kind == 2) {
    // Thue-Morse-like binary + quaternary alternating
    for (let i: i32 = 0; i < MAX_TEXT; i++) {
      const pop = popcnt<u32>(<u32>i) & 3;
      unchecked((textBuf[i] = <u8>pop));
    }
  } else {
    // Random 8-symbol alphabet with injected 48-byte palindromic markers
    for (let i: i32 = 0; i < MAX_TEXT; i++) {
      rng ^= rng << 13;
      rng ^= rng >> 17;
      rng ^= rng << 5;
      unchecked((textBuf[i] = <u8>(rng & 7)));
    }
    for (let base: i32 = 64; base + 48 < MAX_TEXT; base += 192) {
      for (let k: i32 = 0; k < 24; k++) {
        const v: u8 = <u8>((k * 5 + base) & 15);
        unchecked((textBuf[base + k] = v));
        unchecked((textBuf[base + 47 - k] = v));
      }
    }
  }
  return MAX_TEXT;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  for (let c: i32 = 0; c < 4; c++) {
    const n = generateCorpus(c);
    const res = buildAndAnalyzeEertree(n);

    // Verify longest palindrome and sampled distinct palindromes using SIMD128
    if (!verifyPalindromeSimd(getNodeEndPos(res.maxNode), res.maxLen)) {
      return 0xDEAD0001 | <u64>c;
    }
    for (let v: i32 = 2; v < res.distinctCount + 2; v += 7) {
      if (!verifyPalindromeSimd(getNodeEndPos(v), getNodeLen(v))) {
        return 0xDEAD0002 | <u64>v;
      }
    }

    h = mix64(h, <u64>res.distinctCount);
    h = mix64(h, <u64>res.totalOccurrences);
    h = mix64(h, <u64>res.maxLen);
    h = mix64(h, res.checksum);
  }

  return h;
}
