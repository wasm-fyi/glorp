import { ripemd160 } from "./ripemd160";
import { sha256 } from "./sha256";

const VEC_ABC_PTR: usize = memory.data<u8>([0x61, 0x62, 0x63]);
const VEC_MD_PTR: usize = memory.data<u8>([
  0x6d, 0x65, 0x73, 0x73, 0x61, 0x67, 0x65, 0x20,
  0x64, 0x69, 0x67, 0x65, 0x73, 0x74
]);
const EXP_EMPTY_RMD_PTR: usize = memory.data<u8>([
  0x9c, 0x11, 0x85, 0xa5, 0xc5, 0xe9, 0xfc, 0x54, 0x61, 0x28,
  0x08, 0x97, 0x7e, 0xe8, 0xf5, 0x48, 0xb2, 0x25, 0x8d, 0x31
]);
const EXP_ABC_RMD_PTR: usize = memory.data<u8>([
  0x8e, 0xb2, 0x08, 0xf7, 0xe0, 0x5d, 0x98, 0x7a, 0x9b, 0x04,
  0x4a, 0x8e, 0x98, 0xc6, 0xb0, 0x87, 0xf1, 0x5a, 0x0b, 0xfc
]);
const EXP_MD_RMD_PTR: usize = memory.data<u8>([
  0x5d, 0x06, 0x89, 0xef, 0x49, 0xd2, 0xfa, 0xe5, 0x72, 0xb8,
  0x81, 0xb1, 0x23, 0xa8, 0x5f, 0xfa, 0x21, 0x59, 0x5f, 0x36
]);
const EXP_EMPTY_H160_PTR: usize = memory.data<u8>([
  0xb4, 0x72, 0xa2, 0x66, 0xd0, 0xbd, 0x89, 0xc1, 0x37, 0x06,
  0xa4, 0x13, 0x2c, 0xcf, 0xb1, 0x6f, 0x7c, 0x3b, 0x9f, 0xcb
]);

const SHA_DIGEST_PTR: usize = memory.data(32);
const RMD_DIGEST_PTR: usize = memory.data(20);
const PAYLOAD_PTR: usize = memory.data(256);
const HASH_TREE_PTR: usize = memory.data(64 * 20);

function bytesEqual(aPtr: usize, bPtr: usize, len: usize): bool {
  for (let i: usize = 0; i < len; i++) {
    if (load<u8>(aPtr + i) != load<u8>(bPtr + i)) return false;
  }
  return true;
}

function hash160(inPtr: usize, len: usize, out20Ptr: usize): void {
  sha256(inPtr, len, SHA_DIGEST_PTR);
  ripemd160(SHA_DIGEST_PTR, 32, out20Ptr);
}

function mix64(acc: u64, val: u64): u64 {
  acc ^= val;
  acc *= 0x9e3779b97f4a7c15;
  acc ^= acc >>> 30;
  acc *= 0xbf58476d1ce4e5b9;
  acc ^= acc >>> 27;
  return acc;
}

function verifyTestVectors(): bool {
  ripemd160(PAYLOAD_PTR, 0, RMD_DIGEST_PTR);
  if (!bytesEqual(RMD_DIGEST_PTR, EXP_EMPTY_RMD_PTR, 20)) return false;

  ripemd160(VEC_ABC_PTR, 3, RMD_DIGEST_PTR);
  if (!bytesEqual(RMD_DIGEST_PTR, EXP_ABC_RMD_PTR, 20)) return false;

  ripemd160(VEC_MD_PTR, 14, RMD_DIGEST_PTR);
  if (!bytesEqual(RMD_DIGEST_PTR, EXP_MD_RMD_PTR, 20)) return false;

  hash160(PAYLOAD_PTR, 0, RMD_DIGEST_PTR);
  if (!bytesEqual(RMD_DIGEST_PTR, EXP_EMPTY_H160_PTR, 20)) return false;

  return true;
}

export function benchmark(): u64 {
  if (!verifyTestVectors()) {
    return 0xDEAD0001;
  }

  let rng: u64 = 0x243f6a8885a308d3;
  let acc: u64 = 0xcbf29ce484222325;

  // Derive 512 Bitcoin Hash160 address fingerprints across compressed pubkeys (33 B),
  // uncompressed pubkeys (65 B), and P2SH multisig witness scripts (105..200 B).
  for (let i: usize = 0; i < 512; i++) {
    let msgLen: usize = 33;
    const kind = i & 3;
    if (kind == 0) {
      msgLen = 33;
      store<u8>(PAYLOAD_PTR, <u8>(0x02 + (i & 1)));
    } else if (kind == 1) {
      msgLen = 65;
      store<u8>(PAYLOAD_PTR, 0x04);
    } else {
      msgLen = 105 + ((i * 7) & 127);
      store<u8>(PAYLOAD_PTR, 0x52); // OP_2
    }

    for (let j: usize = 1; j < msgLen; j++) {
      rng ^= rng << 13;
      rng ^= rng >>> 7;
      rng ^= rng << 17;
      store<u8>(PAYLOAD_PTR + j, <u8>rng);
    }

    const slot = i & 63;
    hash160(PAYLOAD_PTR, msgLen, HASH_TREE_PTR + slot * 20);

    // Every 64 derivations, fold the 64 Hash160 fingerprints with direct multi-block RIPEMD-160
    if (slot == 63) {
      ripemd160(HASH_TREE_PTR, 64 * 20, RMD_DIGEST_PTR);
      for (let w: usize = 0; w < 5; w++) {
        acc = mix64(acc, <u64>load<u32>(RMD_DIGEST_PTR + (w << 2)));
      }
    }

    const lo = load<u64>(HASH_TREE_PTR + slot * 20);
    const hi = load<u64>(HASH_TREE_PTR + slot * 20 + 8);
    const tail = <u64>load<u32>(HASH_TREE_PTR + slot * 20 + 16);
    acc = mix64(acc, lo ^ hi ^ tail);
  }

  return acc;
}
