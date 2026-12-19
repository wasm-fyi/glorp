import "./abort";
import { sanitizeUtf8, validateUtf8Scalar, validateUtf8Simd } from "./utf8_simd";

const BUF_CAP: i32 = 8192;
const IN_BUF: usize = memory.data(8192);
const OUT_BUF: usize = memory.data(24576);

function fnv64Bytes(h: u64, ptr: usize, len: i32): u64 {
  let x = h;
  for (let i: i32 = 0; i < len; i++) {
    x ^= <u64>load<u8>(ptr + <usize>i);
    x *= 1099511628211;
  }
  return x;
}

function buildValidMultilingualBody(seed: u64, targetLen: i32): i32 {
  let pos: i32 = 0;
  let rng = seed;
  while (pos + 16 < targetLen) {
    rng ^= rng << 13;
    rng ^= rng >> 7;
    rng ^= rng << 17;
    const sel = <i32>(rng & 7);
    if (sel <= 2) {
      // ASCII JSON fragment (12 bytes)
      const ascii = '{"ok":true},';
      for (let i: i32 = 0; i < ascii.length; i++) {
        store<u8>(IN_BUF + <usize>(pos + i), <u8>ascii.charCodeAt(i));
      }
      pos += ascii.length;
    } else if (sel == 3) {
      // 2-byte UTF-8: Latin-1 / Greek / Cyrillic ("é", "Ω", "ж")
      store<u8>(IN_BUF + <usize>pos, 0xC3);
      store<u8>(IN_BUF + <usize>(pos + 1), 0xA9);
      store<u8>(IN_BUF + <usize>(pos + 2), 0xCE);
      store<u8>(IN_BUF + <usize>(pos + 3), 0xA9);
      pos += 4;
    } else if (sel == 4 || sel == 5) {
      // 3-byte UTF-8: CJK + Euro ("中", "€") + boundary U+0800 (E0 A0 80), U+D7FF (ED 9F BF), U+E000 (EE 80 80)
      store<u8>(IN_BUF + <usize>pos, 0xE4);
      store<u8>(IN_BUF + <usize>(pos + 1), 0xB8);
      store<u8>(IN_BUF + <usize>(pos + 2), 0xAD);
      store<u8>(IN_BUF + <usize>(pos + 3), 0xE2);
      store<u8>(IN_BUF + <usize>(pos + 4), 0x82);
      store<u8>(IN_BUF + <usize>(pos + 5), 0xAC);
      store<u8>(IN_BUF + <usize>(pos + 6), 0xED);
      store<u8>(IN_BUF + <usize>(pos + 7), 0x9F);
      store<u8>(IN_BUF + <usize>(pos + 8), 0xBF);
      pos += 9;
    } else {
      // 4-byte UTF-8: Emoji U+1F680 (F0 9F 9A 80) & max codepoint U+10FFFF (F4 8F BF BF)
      store<u8>(IN_BUF + <usize>pos, 0xF0);
      store<u8>(IN_BUF + <usize>(pos + 1), 0x9F);
      store<u8>(IN_BUF + <usize>(pos + 2), 0x9A);
      store<u8>(IN_BUF + <usize>(pos + 3), 0x80);
      store<u8>(IN_BUF + <usize>(pos + 4), 0xF4);
      store<u8>(IN_BUF + <usize>(pos + 5), 0x8F);
      store<u8>(IN_BUF + <usize>(pos + 6), 0xBF);
      store<u8>(IN_BUF + <usize>(pos + 7), 0xBF);
      pos += 8;
    }
  }
  return pos;
}

function testAdversarialVectors(): u64 {
  let h: u64 = 14695981039346656037;

  // Test matrix covering: overlong 2/3/4-byte, surrogates (U+D800, U+DFFF), >U+10FFFF (F4 90 80 80, F5..FF),
  // stray continuation, truncated across 16-byte SIMD boundaries (offset 13, 14, 15, 16, 17)
  const badSeqs: StaticArray<u8> = [
    0xC0, 0xAF, 0x00, 0x00,       // overlong 2-byte '/'
    0xC1, 0xBF, 0x00, 0x00,       // overlong 2-byte
    0xE0, 0x9F, 0xBF, 0x00,       // overlong 3-byte (E0 80..9F)
    0xED, 0xA0, 0x80, 0x00,       // UTF-16 high surrogate U+D800
    0xED, 0xBF, 0xBF, 0x00,       // UTF-16 low surrogate U+DFFF
    0xF0, 0x8F, 0xBF, 0xBF,       // overlong 4-byte (F0 80..8F)
    0xF4, 0x90, 0x80, 0x80,       // > U+10FFFF
    0xF5, 0x80, 0x80, 0x80,       // F5 lead byte
    0x80, 0x41, 0x42, 0x43,       // stray continuation
    0xE2, 0x82, 0x41, 0x41,       // truncated 3-byte before ASCII
    0xF0, 0x9F, 0x9A, 0x41,       // truncated 4-byte before ASCII
    0xC2, 0x80, 0x80, 0x41,       // extra continuation after 2-byte
    0xE2, 0x82, 0xAC, 0x80,       // extra continuation after 3-byte
  ];

  const offsets: StaticArray<i32> = [0, 13, 14, 15, 16, 17, 31];
  const numCases = badSeqs.length >> 2;

  for (let o: i32 = 0; o < offsets.length; o++) {
    const pad = offsets[o];
    for (let c: i32 = 0; c < numCases; c++) {
      const total = pad + 4;
      memory.fill(IN_BUF, 0x41, <usize>pad); // 'A' padding across 16-byte SIMD lane boundaries
      for (let k: i32 = 0; k < 4; k++) {
        store<u8>(IN_BUF + <usize>(pad + k), badSeqs[(c << 2) + k]);
      }
      const simdOk = validateUtf8Simd(IN_BUF, total);
      const scalarOk = validateUtf8Scalar(IN_BUF, total);
      if (simdOk || simdOk != scalarOk) {
        return 0xDEAD0001 + <u64>(o * 100 + c);
      }

      const sanLen = sanitizeUtf8(IN_BUF, total, OUT_BUF, 24576);
      if (!validateUtf8Simd(OUT_BUF, sanLen)) {
        return 0xDEAD1001 + <u64>(o * 100 + c);
      }
      h ^= <u64>sanLen;
      h *= 1099511628211;
      h = fnv64Bytes(h, OUT_BUF, sanLen);
    }

    // Also test truncated sequences right at end of buffer (no trailing ASCII)
    const truncLens: StaticArray<i32> = [1, 2, 3];
    for (let tl: i32 = 0; tl < truncLens.length; tl++) {
      const tlen = truncLens[tl];
      const total = pad + tlen;
      memory.fill(IN_BUF, 0x41, <usize>pad);
      store<u8>(IN_BUF + <usize>pad, 0xF0);
      if (tlen >= 2) store<u8>(IN_BUF + <usize>(pad + 1), 0x9F);
      if (tlen >= 3) store<u8>(IN_BUF + <usize>(pad + 2), 0x9A);
      if (validateUtf8Simd(IN_BUF, total) || validateUtf8Scalar(IN_BUF, total)) {
        return 0xDEAD2001;
      }
      const sanLen = sanitizeUtf8(IN_BUF, total, OUT_BUF, 24576);
      if (!validateUtf8Simd(OUT_BUF, sanLen)) return 0xDEAD2002;
      h = fnv64Bytes(h, OUT_BUF, sanLen);
    }
  }

  return h;
}

export function benchmark(): u64 {
  let h = testAdversarialVectors();
  if ((h >> 16) == 0xDEAD) return h;

  // Benchmark valid ASCII fast-path + multilingual UTF-8 HTTP proxy bodies
  for (let round: i32 = 0; round < 16; round++) {
    // 1. Pure ASCII HTTP/JSON payload (4099 bytes -> exercises 16-byte ASCII fast-path + tail)
    const asciiLen: i32 = 4099;
    memory.fill(IN_BUF, 0x61, <usize>asciiLen);
    if (!validateUtf8Simd(IN_BUF, asciiLen)) return 0xDEAD3001;
    const outA = sanitizeUtf8(IN_BUF, asciiLen, OUT_BUF, 24576);
    if (outA != asciiLen) return 0xDEAD3002;
    h ^= <u64>outA;
    h *= 1099511628211;

    // 2. Multilingual UTF-8 payload (~4000 bytes, varying lengths across all mod-16 boundaries)
    const mLen = buildValidMultilingualBody(0x9E3779B97F4A7C15 + <u64>round, 3900 + (round & 15));
    const simdOk = validateUtf8Simd(IN_BUF, mLen);
    const scalarOk = validateUtf8Scalar(IN_BUF, mLen);
    if (!simdOk || !scalarOk) return 0xDEAD3003;
    h = fnv64Bytes(h, IN_BUF, mLen);

    // 3. Inject an isolated invalid byte at a moving boundary and sanitize it
    const badPos = 15 + round * 17;
    if (badPos < mLen) {
      store<u8>(IN_BUF + <usize>badPos, 0xED); // forces invalid surrogate / incomplete depending on neighbor
      if (badPos + 1 < mLen) store<u8>(IN_BUF + <usize>(badPos + 1), 0xA0);
      if (validateUtf8Simd(IN_BUF, mLen) != validateUtf8Scalar(IN_BUF, mLen)) {
        return 0xDEAD3004;
      }
      const sanLen = sanitizeUtf8(IN_BUF, mLen, OUT_BUF, 24576);
      if (!validateUtf8Simd(OUT_BUF, sanLen)) return 0xDEAD3005;
      h = fnv64Bytes(h, OUT_BUF, sanLen);
    }
  }

  return h;
}
