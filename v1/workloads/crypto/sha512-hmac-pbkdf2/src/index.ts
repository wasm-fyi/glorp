import { hmacSha512, pbkdf2HmacSha512 } from "./hmac_pbkdf2";
import { SHA512_CTX_SIZE, sha512, sha512Final, sha512Init, sha512Update } from "./sha512";
import { bytesEq, verifyVectors } from "./vectors";

const BUF_MSG: usize = memory.data(8192);
const BUF_PASS: usize = memory.data(64);
const BUF_SALT: usize = memory.data(32);
const BUF_KEY: usize = memory.data(160);
const BUF_DK: usize = memory.data(128);
const BUF_HASH1: usize = memory.data(64);
const BUF_HASH2: usize = memory.data(64);
const STREAM_CTX: usize = memory.data(SHA512_CTX_SIZE);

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

function fillPattern(dst: usize, len: i32, seed: u64): void {
  let s = seed;
  for (let i: i32 = 0; i < len; i++) {
    s += 0x9e3779b97f4a7c15;
    let z = s;
    z = (z ^ (z >>> 30)) * 0xbf58476d1ce4e5b9;
    z = (z ^ (z >>> 27)) * 0x94d049bb133111eb;
    z ^= z >>> 31;
    store<u8>(dst + <usize>i, <u8>(z >>> 24));
  }
}

export function benchmark(): u64 {
  if (!verifyVectors()) {
    return 0xdead000100000001;
  }

  let digest: u64 = 0xcbf29ce484222325;

  // Phase 1: Chunked SHA-512 streaming across block-padding boundaries up to 8 KiB
  const lengths = memory.data<i32>([111, 128, 513, 2048, 8192]);
  const steps = memory.data<i32>([17, 63, 128, 251, 512]);
  for (let idx: i32 = 0; idx < 5; idx++) {
    const n = load<i32>(lengths + <usize>(idx << 2));
    const step = load<i32>(steps + <usize>(idx << 2));
    fillPattern(BUF_MSG, n, 0x243f6a8885a308d3 ^ (<u64>idx * 0x9e3779b97f4a7c15));

    sha512(BUF_MSG, n, BUF_HASH1);

    sha512Init(STREAM_CTX);
    let off: i32 = 0;
    while (off < n) {
      let end = off + step;
      if (end > n) end = n;
      sha512Update(STREAM_CTX, BUF_MSG + <usize>off, end - off);
      off = end;
    }
    sha512Final(STREAM_CTX, BUF_HASH2);

    if (!bytesEq(BUF_HASH1, BUF_HASH2, 64)) {
      return 0xdead000200000000 | <u64>idx;
    }
    digest = foldBuf(digest, BUF_HASH1, 64);
  }

  // Phase 2: HMAC-SHA512 over short and oversized (>128B) keys
  const keyLens = memory.data<i32>([32, 64, 128, 160]);
  for (let k: i32 = 0; k < 4; k++) {
    const kl = load<i32>(keyLens + <usize>(k << 2));
    const ml: i32 = 100 + k * 333;
    fillPattern(BUF_KEY, kl, 0x13198a2e03707344 ^ (<u64>k * 0xbf58476d1ce4e5b9));
    fillPattern(BUF_MSG, ml, 0xa4093822299f31d0 ^ (<u64>k * 0x94d049bb133111eb));
    hmacSha512(BUF_KEY, kl, BUF_MSG, ml, BUF_HASH1);
    digest = foldBuf(digest, BUF_HASH1, 64);
  }

  // Phase 3: Multi-thousand-iteration PBKDF2-HMAC-SHA512 password key stretching
  const iters = memory.data<i32>([2048, 3072]);
  const dkLens = memory.data<i32>([80, 96]);
  for (let t: i32 = 0; t < 2; t++) {
    fillPattern(BUF_PASS, 24 + t * 8, 0x452821e638d01377 ^ (<u64>t * 0x9e3779b97f4a7c15));
    fillPattern(BUF_SALT, 16 + t * 8, 0x082efa98ec4e6c89 ^ (<u64>t * 0xbf58476d1ce4e5b9));
    const dkLen = load<i32>(dkLens + <usize>(t << 2));
    pbkdf2HmacSha512(BUF_PASS, 24 + t * 8, BUF_SALT, 16 + t * 8, load<i32>(iters + <usize>(t << 2)), BUF_DK, dkLen);
    digest = foldBuf(digest, BUF_DK, dkLen);
  }

  return digest;
}
