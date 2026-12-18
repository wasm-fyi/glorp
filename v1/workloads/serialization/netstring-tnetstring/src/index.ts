// Benchmark entrypoint: DJB Netstring + Typed-Netstring (TNetstring) self-delimiting framing codec.

import { copyBytes, bytesEqual, fnv1aBytes, fnv1aU64, splitmix64 } from "./mem";
import { netstringEncode, netstringDecode } from "./netstring";
import {
  ARENA_A, ARENA_B, TAG_LIST, TAG_DICT,
  tnetEncode, tnetDecode, tnetNodesEqual
} from "./tnetstring";

const WIRE_A: usize = memory.data(65536);
const WIRE_B: usize = memory.data(65536);
const PAYLOAD_TMP: usize = memory.data(2048);
const KEY_TMP: usize = memory.data(64);
const RNG_STATE: usize = memory.data(8);
const OUT_A: usize = memory.data(8);
const OUT_B: usize = memory.data(8);

function writeStrBytes(dst: usize, s: string): i32 {
  const n: i32 = s.length;
  for (let i: i32 = 0; i < n; i++) {
    store<u8>(dst + <usize>i, <u8>s.charCodeAt(i));
  }
  return n;
}

function makeRandomAscii(dst: usize, len: i32): void {
  for (let i: i32 = 0; i < len; i++) {
    const r: u64 = splitmix64(RNG_STATE);
    store<u8>(dst + <usize>i, <u8>(97 + <i32>(r % 26)));
  }
}

function makeRandomBytes(dst: usize, len: i32): void {
  for (let i: i32 = 0; i < len; i++) {
    const r: u64 = splitmix64(RNG_STATE);
    // Include ':', ',', '}', ']', '\0' to prove binary-safe framing
    const sel: u32 = <u32>(r & 15);
    if (sel == 0) store<u8>(dst + <usize>i, 58);
    else if (sel == 1) store<u8>(dst + <usize>i, 44);
    else if (sel == 2) store<u8>(dst + <usize>i, 125);
    else if (sel == 3) store<u8>(dst + <usize>i, 0);
    else store<u8>(dst + <usize>i, <u8>(r >>> 24));
  }
}

function verifySpecVectors(): bool {
  // 1. DJB Netstring spec vectors: "12:hello world!," and "0:,"
  const n1: i32 = writeStrBytes(PAYLOAD_TMP, "hello world!");
  let p: i32 = netstringEncode(PAYLOAD_TMP, n1, WIRE_A, 0, 65536);
  if (p < 0) return false;
  p = netstringEncode(PAYLOAD_TMP, 0, WIRE_A, p, 65536);
  if (p != 19) return false; // 16 + 3

  let decPos: i32 = netstringDecode(WIRE_A, 0, p, OUT_A, OUT_B);
  if (decPos != 16 || load<i32>(OUT_B) != 12) return false;
  if (!bytesEqual(WIRE_A + <usize>load<i32>(OUT_A), PAYLOAD_TMP, 12)) return false;

  decPos = netstringDecode(WIRE_A, decPos, p, OUT_A, OUT_B);
  if (decPos != 19 || load<i32>(OUT_B) != 0) return false;

  // 2. Reject invalid netstrings: leading zero "05:hello," and bad terminator "5:hello;"
  const bad1: i32 = writeStrBytes(WIRE_B, "05:hello,");
  if (netstringDecode(WIRE_B, 0, bad1, OUT_A, OUT_B) >= 0) return false;
  const bad2: i32 = writeStrBytes(WIRE_B, "5:hello;");
  if (netstringDecode(WIRE_B, 0, bad2, OUT_A, OUT_B) >= 0) return false;

  // 3. TNetstring vector: "23:5:12345#5:hello,4:true!]"
  ARENA_A.reset();
  const vecLen: i32 = writeStrBytes(WIRE_B, "23:5:12345#5:hello,4:true!]");
  const root: i32 = tnetDecode(ARENA_A, WIRE_B, 0, vecLen, OUT_A);
  if (root < 0 || load<i32>(OUT_A) != vecLen) return false;
  const encEnd: i32 = tnetEncode(ARENA_A, root, WIRE_A, 0, 65536);
  if (encEnd != vecLen || !bytesEqual(WIRE_A, WIRE_B, vecLen)) return false;

  // 4. Reject TNetstring dict with non-string key: "10:1:5#1:1#}"
  ARENA_B.reset();
  const badDict: i32 = writeStrBytes(WIRE_B, "10:1:5#1:1#}");
  if (tnetDecode(ARENA_B, WIRE_B, 0, badDict, OUT_A) >= 0) return false;

  return true;
}

export function benchmark(): u64 {
  store<u64>(RNG_STATE, 0x4e4554535452494e); // "NETSTRIN"

  if (!verifySpecVectors()) {
    return 0xDEAD0001;
  }

  let checksum: u64 = 0xcbf29ce484222325;

  for (let round: i32 = 0; round < 24; round++) {
    ARENA_A.reset();
    ARENA_B.reset();

    // Build nested TNetstring root dict
    const rootDict: i32 = ARENA_A.newContainer(TAG_DICT);
    if (rootDict < 0) return 0xDEAD0002;

    for (let k: i32 = 0; k < 6; k++) {
      const klen: i32 = 4 + <i32>(splitmix64(RNG_STATE) % 8);
      makeRandomAscii(KEY_TMP, klen);
      const keyNode: i32 = ARENA_A.newBytes(KEY_TMP, klen);
      ARENA_A.appendChild(rootDict, keyNode);

      if (k == 0) {
        ARENA_A.appendChild(rootDict, ARENA_A.newInt(<i64>(splitmix64(RNG_STATE) & 0x7fffffffffffffff) - 0x3fffffffffffffff));
      } else if (k == 1) {
        ARENA_A.appendChild(rootDict, ARENA_A.newFloatScaled(<i64>((<i32>(splitmix64(RNG_STATE) & 0x1fffffff)) - 0x0fffffff) * 100));
      } else if (k == 2) {
        ARENA_A.appendChild(rootDict, ARENA_A.newBool((round & 1) == 0));
      } else if (k == 3) {
        ARENA_A.appendChild(rootDict, ARENA_A.newNull());
      } else if (k == 4) {
        const blen: i32 = 16 + <i32>(splitmix64(RNG_STATE) % 96);
        makeRandomBytes(PAYLOAD_TMP, blen);
        ARENA_A.appendChild(rootDict, ARENA_A.newBytes(PAYLOAD_TMP, blen));
      } else {
        // Nested list of mixed sub-dicts and scalars
        const lst: i32 = ARENA_A.newContainer(TAG_LIST);
        for (let m: i32 = 0; m < 5; m++) {
          const sub: i32 = ARENA_A.newContainer(TAG_DICT);
          const kl: i32 = writeStrBytes(KEY_TMP, "id");
          ARENA_A.appendChild(sub, ARENA_A.newBytes(KEY_TMP, kl));
          ARENA_A.appendChild(sub, ARENA_A.newInt(<i64>(round * 100 + m)));
          const kl2: i32 = writeStrBytes(KEY_TMP, "blob");
          ARENA_A.appendChild(sub, ARENA_A.newBytes(KEY_TMP, kl2));
          const sl: i32 = 8 + <i32>(splitmix64(RNG_STATE) % 32);
          makeRandomBytes(PAYLOAD_TMP, sl);
          ARENA_A.appendChild(sub, ARENA_A.newBytes(PAYLOAD_TMP, sl));
          ARENA_A.appendChild(lst, sub);
        }
        ARENA_A.appendChild(rootDict, lst);
      }
    }

    // Encode TNetstring to WIRE_A, then wrap in DJB Netstring batch in WIRE_B
    const tlen: i32 = tnetEncode(ARENA_A, rootDict, WIRE_A, 0, 65536);
    if (tlen <= 0) return 0xDEAD0003;
    checksum = fnv1aBytes(checksum, WIRE_A, tlen);

    // Also frame 8 chunks via DJB Netstrings into WIRE_B and stream-unframe them
    let nsPos: i32 = netstringEncode(WIRE_A, tlen, WIRE_B, 0, 65536);
    if (nsPos < 0) return 0xDEAD0004;
    for (let c: i32 = 0; c < 8; c++) {
      const clen: i32 = <i32>(splitmix64(RNG_STATE) % 128);
      makeRandomBytes(PAYLOAD_TMP, clen);
      nsPos = netstringEncode(PAYLOAD_TMP, clen, WIRE_B, nsPos, 65536);
      if (nsPos < 0) return 0xDEAD0005;
    }
    checksum = fnv1aBytes(checksum, WIRE_B, nsPos);

    // Unframe first DJB netstring and confirm exact match with WIRE_A
    let cur: i32 = netstringDecode(WIRE_B, 0, nsPos, OUT_A, OUT_B);
    if (cur < 0 || load<i32>(OUT_B) != tlen) return 0xDEAD0006;
    const innerOff: i32 = load<i32>(OUT_A);
    if (!bytesEqual(WIRE_B + <usize>innerOff, WIRE_A, tlen)) return 0xDEAD0007;

    // Unframe remaining 8 DJB netstrings
    for (let c: i32 = 0; c < 8; c++) {
      cur = netstringDecode(WIRE_B, cur, nsPos, OUT_A, OUT_B);
      if (cur < 0) return 0xDEAD0008;
      checksum = fnv1aBytes(checksum, WIRE_B + <usize>load<i32>(OUT_A), load<i32>(OUT_B));
    }
    if (cur != nsPos) return 0xDEAD0009;

    // Decode TNetstring back into ARENA_B and verify structural + canonical re-encode equality
    const decRoot: i32 = tnetDecode(ARENA_B, WIRE_A, 0, tlen, OUT_A);
    if (decRoot < 0 || load<i32>(OUT_A) != tlen) return 0xDEAD000a;
    if (!tnetNodesEqual(ARENA_A, rootDict, ARENA_B, decRoot)) return 0xDEAD000b;

    const reLen: i32 = tnetEncode(ARENA_B, decRoot, WIRE_B, 0, 65536);
    if (reLen != tlen || !bytesEqual(WIRE_A, WIRE_B, tlen)) return 0xDEAD000c;
    checksum = fnv1aU64(checksum, <u64>tlen);
  }

  return checksum;
}
