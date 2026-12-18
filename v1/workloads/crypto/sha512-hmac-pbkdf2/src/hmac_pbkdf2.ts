import {
  SHA512_CTX_SIZE,
  sha512,
  sha512CopyState,
  sha512Final,
  sha512Init,
  sha512Update,
} from "./sha512";

const KEY_BLOCK: usize = memory.data(128);
const PAD_BLOCK: usize = memory.data(128);
const INNER_HASH: usize = memory.data(64);
const U_BUF: usize = memory.data(64);
const T_BUF: usize = memory.data(64);
const SALT_CTR: usize = memory.data(256);

const IPAD_BASE_CTX: usize = memory.data(SHA512_CTX_SIZE);
const OPAD_BASE_CTX: usize = memory.data(SHA512_CTX_SIZE);
const WORK_CTX: usize = memory.data(SHA512_CTX_SIZE);

function prepareHmacKeyPads(keyPtr: usize, keyLen: i32): void {
  for (let i: i32 = 0; i < 128; i++) {
    store<u8>(KEY_BLOCK + <usize>i, 0);
  }
  if (keyLen > 128) {
    sha512(keyPtr, keyLen, KEY_BLOCK);
  } else {
    for (let i: i32 = 0; i < keyLen; i++) {
      store<u8>(KEY_BLOCK + <usize>i, load<u8>(keyPtr + <usize>i));
    }
  }

  // Precompute inner padded state
  sha512Init(IPAD_BASE_CTX);
  for (let i: i32 = 0; i < 128; i++) {
    store<u8>(PAD_BLOCK + <usize>i, load<u8>(KEY_BLOCK + <usize>i) ^ 0x36);
  }
  sha512Update(IPAD_BASE_CTX, PAD_BLOCK, 128);

  // Precompute outer padded state
  sha512Init(OPAD_BASE_CTX);
  for (let i: i32 = 0; i < 128; i++) {
    store<u8>(PAD_BLOCK + <usize>i, load<u8>(KEY_BLOCK + <usize>i) ^ 0x5c);
  }
  sha512Update(OPAD_BASE_CTX, PAD_BLOCK, 128);
}

export function hmacSha512(
  keyPtr: usize,
  keyLen: i32,
  msgPtr: usize,
  msgLen: i32,
  outPtr: usize
): void {
  prepareHmacKeyPads(keyPtr, keyLen);

  sha512CopyState(WORK_CTX, IPAD_BASE_CTX);
  sha512Update(WORK_CTX, msgPtr, msgLen);
  sha512Final(WORK_CTX, INNER_HASH);

  sha512CopyState(WORK_CTX, OPAD_BASE_CTX);
  sha512Update(WORK_CTX, INNER_HASH, 64);
  sha512Final(WORK_CTX, outPtr);
}

export function pbkdf2HmacSha512(
  passPtr: usize,
  passLen: i32,
  saltPtr: usize,
  saltLen: i32,
  iterations: i32,
  dkPtr: usize,
  dkLen: i32
): void {
  prepareHmacKeyPads(passPtr, passLen);

  let pos: i32 = 0;
  let blockIndex: u32 = 1;

  while (pos < dkLen) {
    // U_1 = PRF(P, S || INT_32_BE(i))
    for (let i: i32 = 0; i < saltLen; i++) {
      store<u8>(SALT_CTR + <usize>i, load<u8>(saltPtr + <usize>i));
    }
    store<u8>(SALT_CTR + <usize>saltLen + 0, <u8>((blockIndex >>> 24) & 0xff));
    store<u8>(SALT_CTR + <usize>saltLen + 1, <u8>((blockIndex >>> 16) & 0xff));
    store<u8>(SALT_CTR + <usize>saltLen + 2, <u8>((blockIndex >>> 8) & 0xff));
    store<u8>(SALT_CTR + <usize>saltLen + 3, <u8>(blockIndex & 0xff));

    sha512CopyState(WORK_CTX, IPAD_BASE_CTX);
    sha512Update(WORK_CTX, SALT_CTR, saltLen + 4);
    sha512Final(WORK_CTX, INNER_HASH);

    sha512CopyState(WORK_CTX, OPAD_BASE_CTX);
    sha512Update(WORK_CTX, INNER_HASH, 64);
    sha512Final(WORK_CTX, U_BUF);

    for (let k: i32 = 0; k < 64; k++) {
      store<u8>(T_BUF + <usize>k, load<u8>(U_BUF + <usize>k));
    }

    // U_2 .. U_c
    for (let iter: i32 = 1; iter < iterations; iter++) {
      sha512CopyState(WORK_CTX, IPAD_BASE_CTX);
      sha512Update(WORK_CTX, U_BUF, 64);
      sha512Final(WORK_CTX, INNER_HASH);

      sha512CopyState(WORK_CTX, OPAD_BASE_CTX);
      sha512Update(WORK_CTX, INNER_HASH, 64);
      sha512Final(WORK_CTX, U_BUF);

      for (let k: i32 = 0; k < 64; k++) {
        store<u8>(T_BUF + <usize>k, load<u8>(T_BUF + <usize>k) ^ load<u8>(U_BUF + <usize>k));
      }
    }

    let take = dkLen - pos;
    if (take > 64) take = 64;
    for (let k: i32 = 0; k < take; k++) {
      store<u8>(dkPtr + <usize>(pos + k), load<u8>(T_BUF + <usize>k));
    }

    pos += take;
    blockIndex += 1;
  }
}
