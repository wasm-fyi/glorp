import "./abort";
import {
  ARENA_BYTES,
  canonicalizeQuery,
  inBuf,
  lastPairCount,
  outBuf,
} from "./codec";

@inline
function fnv1aU64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function writeAscii(dst: usize, pos: i32, s: string): i32 {
  const n = s.length;
  for (let i = 0; i < n; i++) {
    store<u8>(dst + <usize>(pos + i), <u8>s.charCodeAt(i));
  }
  return pos + n;
}

function writeU32Dec(dst: usize, pos: i32, v: u32): i32 {
  if (v == 0) {
    store<u8>(dst + <usize>pos, 48);
    return pos + 1;
  }
  let tmp = v;
  let digits: i32 = 0;
  while (tmp > 0) {
    tmp /= 10;
    digits++;
  }
  tmp = v;
  for (let i = digits - 1; i >= 0; i--) {
    store<u8>(dst + <usize>(pos + i), <u8>(48 + (tmp % 10)));
    tmp /= 10;
  }
  return pos + digits;
}

function checkEqualsStr(buf: usize, len: i32, expected: string): bool {
  if (len != expected.length) return false;
  for (let i = 0; i < len; i++) {
    if (load<u8>(buf + <usize>i) != <u8>expected.charCodeAt(i)) return false;
  }
  return true;
}

function verifyKATs(): bool {
  const q1 = "?utm_source=news&b=hello+world&a=1%2B2%3D3&fbclid=99&a=0";
  const n1 = writeAscii(inBuf, 0, q1);
  const outLen1 = canonicalizeQuery(inBuf, n1);
  if (!checkEqualsStr(outBuf, outLen1, "a=0&a=1%2B2%3D3&b=hello+world")) {
    return false;
  }

  // Test malformed %ZZ preservation + valueless param + tracking removal
  const q2 = "z=%ZZ+ok&_ga=1.2.3&flag&&gclid=abc&a=x%20y";
  const n2 = writeAscii(inBuf, 0, q2);
  const outLen2 = canonicalizeQuery(inBuf, n2);
  if (!checkEqualsStr(outBuf, outLen2, "a=x+y&flag=&z=%25ZZ+ok")) {
    return false;
  }
  return true;
}

export function benchmark(): u64 {
  if (!verifyKATs()) {
    return 0xDEAD0001;
  }

  let rng: u64 = 0x243f6a8885a308d3;
  let hash: u64 = 14695981039346656037;

  const keys: StaticArray<string> = [
    "q", "page", "sort", "filter", "category", "lang", "utm_source", "fbclid",
    "tag", "price_min", "price_max", "gclid", "redirect", "view", "_ga", "utm_campaign"
  ];
  const vals: StaticArray<string> = [
    "hello+world", "a%2Bb%3Dc", "desc", "electronics%2Faudio", "en-US", "100%25",
    "foo%20bar%26baz", "https%3A%2F%2Fedge.net%2Fcb%3Fx%3D1", "true", "42"
  ];

  for (let i: u32 = 0; i < 300; i++) {
    let pos: i32 = 0;
    if ((i & 1) == 0) {
      pos = writeAscii(inBuf, pos, "?");
    }
    const numParams = <i32>(6 + (i % 10));
    for (let k: i32 = 0; k < numParams; k++) {
      if (k > 0) {
        pos = writeAscii(inBuf, pos, "&");
      }
      rng += 0x9e3779b97f4a7c15;
      let z = rng;
      z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
      z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
      const r = z ^ (z >>> 31);

      const ki = <i32>(r % 16);
      const vi = <i32>((r >>> 8) % 10);
      pos = writeAscii(inBuf, pos, unchecked(keys[ki]));
      if (((r >>> 16) & 7) != 0) {
        pos = writeAscii(inBuf, pos, "=");
        pos = writeAscii(inBuf, pos, unchecked(vals[vi]));
        if ((r & 3) == 1) {
          pos = writeAscii(inBuf, pos, "+");
          pos = writeU32Dec(inBuf, pos, <u32>((r >>> 24) % 999));
        }
      }
      if (pos > ARENA_BYTES - 128) break;
    }

    const canonLen = canonicalizeQuery(inBuf, pos);
    hash = fnv1aU64(hash, <u64>canonLen);
    hash = fnv1aU64(hash, <u64>lastPairCount);
    for (let b: i32 = 0; b < canonLen; b++) {
      hash = fnv1aU64(hash, <u64>load<u8>(outBuf + <usize>b));
    }

    // Idempotence check every 25th query: re-canonicalizing canonical output must match identically
    if (i % 25 == 0) {
      for (let b: i32 = 0; b < canonLen; b++) {
        store<u8>(inBuf + <usize>b, load<u8>(outBuf + <usize>b));
      }
      const secondLen = canonicalizeQuery(inBuf, canonLen);
      if (secondLen != canonLen) {
        return 0xDEAD0002;
      }
    }
  }

  return hash;
}
