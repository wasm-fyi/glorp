import {
  activeOffset,
  activeSeg,
  bitcaskReset,
  compactionsDone,
  computeKeydirFingerprint,
  deadBytes,
  HEADER_SIZE,
  kvDelete,
  kvGet,
  kvPut,
  mergeCompact,
  recoverFromLog,
  SEG_0,
  SEG_1,
  verifyRecordAt,
} from "./bitcask";
import { fnv1a32 } from "./crc32";
import { keydirCount } from "./keydir";

const NUM_KEYS: u32 = 256;
const ORACLE_PRESENT: usize = memory.data(NUM_KEYS);
const ORACLE_VHASH: usize = memory.data(NUM_KEYS * 4);
const ORACLE_VLEN: usize = memory.data(NUM_KEYS * 4);

const TMP_KEY: usize = memory.data(64);
const TMP_VAL: usize = memory.data(256);
const OUT_VAL: usize = memory.data(256);
const OUT_LEN: usize = memory.data(4);

function mix64(h: u64, v: u64): u64 {
  let x = h ^ v;
  x *= 0x100000001b3;
  x ^= x >> 33;
  x *= 0xff51afd7ed558ccd;
  x ^= x >> 33;
  return x;
}

function xorshift(s: u64): u64 {
  s ^= s << 13;
  s ^= s >> 7;
  s ^= s << 17;
  return s;
}

function makeKey(kid: u32): u32 {
  // Deterministic 8..15 byte key
  const ksz: u32 = 8 + (kid & 7);
  store<u8>(TMP_KEY, 0x6b); // 'k'
  store<u8>(TMP_KEY + 1, 0x76); // 'v'
  store<u8>(TMP_KEY + 2, <u8>(kid & 0xff));
  store<u8>(TMP_KEY + 3, <u8>((kid >> 4) ^ 0x5a));
  for (let i: u32 = 4; i < ksz; i++) {
    store<u8>(TMP_KEY + <usize>i, <u8>((kid * 31 + i * 17) & 0xff));
  }
  return ksz;
}

function makeVal(seed: u64, vsz: u32): u32 {
  let s = seed | 1;
  for (let i: u32 = 0; i < vsz; i++) {
    if ((i & 7) == 0) s = xorshift(s);
    store<u8>(TMP_VAL + <usize>i, <u8>(s & 0xff));
    s >>= 8;
  }
  return fnv1a32(TMP_VAL, vsz);
}

function verifyAgainstOracle(): u64 {
  let acc: u64 = 0xcbf29ce484222325;
  let liveOracle: u32 = 0;

  for (let k: u32 = 0; k < NUM_KEYS; k++) {
    const ksz = makeKey(k);
    const present = load<u8>(ORACLE_PRESENT + <usize>k);
    const ok = kvGet(TMP_KEY, ksz, OUT_VAL, OUT_LEN);

    if (present == 1) {
      liveOracle++;
      if (!ok) return 0;
      const gotLen = load<u32>(OUT_LEN);
      const expLen = load<u32>(ORACLE_VLEN + (<usize>k) * 4);
      if (gotLen != expLen) return 0;
      const gotHash = fnv1a32(OUT_VAL, gotLen);
      const expHash = load<u32>(ORACLE_VHASH + (<usize>k) * 4);
      if (gotHash != expHash) return 0;
      acc = mix64(acc, (<u64>gotHash << 32) | <u64>gotLen);
    } else {
      if (ok) return 0;
    }
  }

  if (liveOracle != keydirCount) return 0;
  return acc;
}

export function benchmark(): u64 {
  bitcaskReset();
  for (let k: u32 = 0; k < NUM_KEYS; k++) {
    store<u8>(ORACLE_PRESENT + <usize>k, 0);
    store<u32>(ORACLE_VHASH + (<usize>k) * 4, 0);
    store<u32>(ORACLE_VLEN + (<usize>k) * 4, 0);
  }

  let rng: u64 = 0x9e3779b97f4a7c15;
  let digest: u64 = 0xcbf29ce484222325;

  // Phase 1: 1,200 mixed Put / Overwrite / Delete / Get operations with hot-key skew
  for (let op: u32 = 0; op < 1200; op++) {
    rng = xorshift(rng);
    // Skewed key selection: 70% hit hot keys 0..47, 30% hit cold keys 0..255
    const kid: u32 = (rng % 10) < 7 ? <u32>((rng >> 8) % 48) : <u32>((rng >> 8) % NUM_KEYS);
    const ksz = makeKey(kid);
    const action = (rng >> 20) % 10;

    if (action < 6 || op < 160) {
      // PUT / OVERWRITE
      const vsz: u32 = 24 + <u32>((rng >> 28) % 160);
      const vhash = makeVal(rng ^ (<u64>op * 0x517cc1b727220a95), vsz);
      if (!kvPut(TMP_KEY, ksz, TMP_VAL, vsz)) return 0xDEAD0001;
      store<u8>(ORACLE_PRESENT + <usize>kid, 1);
      store<u32>(ORACLE_VHASH + (<usize>kid) * 4, vhash);
      store<u32>(ORACLE_VLEN + (<usize>kid) * 4, vsz);
    } else if (action < 8) {
      // DELETE
      if (!kvDelete(TMP_KEY, ksz)) return 0xDEAD0002;
      store<u8>(ORACLE_PRESENT + <usize>kid, 0);
    } else {
      // GET spot check
      const ok = kvGet(TMP_KEY, ksz, OUT_VAL, OUT_LEN);
      const pres = load<u8>(ORACLE_PRESENT + <usize>kid);
      if ((pres == 1) != ok) return 0xDEAD0003;
      if (ok) {
        const gl = load<u32>(OUT_LEN);
        if (gl != load<u32>(ORACLE_VLEN + (<usize>kid) * 4)) return 0xDEAD0004;
        if (fnv1a32(OUT_VAL, gl) != load<u32>(ORACLE_VHASH + (<usize>kid) * 4)) return 0xDEAD0005;
        digest = mix64(digest, <u64>gl ^ (<u64>kid << 16));
      }
    }

    // Trigger Bitcask merge compaction whenever dead-record bloat exceeds 50%
    if (activeOffset > 16384 && deadBytes * 2 > activeOffset) {
      if (!mergeCompact()) return 0xDEAD0006;
    }
  }

  // Verify pre-final-compaction oracle consistency
  const h1 = verifyAgainstOracle();
  if (h1 == 0) return 0xDEAD0007;
  digest = mix64(digest, h1);

  // Phase 2: Explicit merge compaction & dead-byte reclamation verification
  if (!mergeCompact()) return 0xDEAD0008;
  if (deadBytes != 0) return 0xDEAD0009;
  const h2 = verifyAgainstOracle();
  if (h2 != h1) return 0xDEAD000A;

  // Phase 3: Crash recovery test — wipe keydir and rebuild by scanning sequential CRC log
  const preRecFp = computeKeydirFingerprint();
  const replayed = recoverFromLog();
  if (replayed == 0xffffffff || replayed != keydirCount) return 0xDEAD000B;
  const postRecFp = computeKeydirFingerprint();
  if (postRecFp != preRecFp) return 0xDEAD000C;

  const h3 = verifyAgainstOracle();
  if (h3 != h1) return 0xDEAD000D;

  // Phase 4: Verify CRC-32 tamper detection on first record in active segment
  if (activeOffset >= HEADER_SIZE + 8) {
    const segBase = activeSeg == 0 ? SEG_0 : SEG_1;
    const origByte = load<u8>(segBase + HEADER_SIZE);
    store<u8>(segBase + HEADER_SIZE, origByte ^ 0x40);
    if (verifyRecordAt(activeSeg, 0)) return 0xDEAD000E; // Must detect corruption!
    store<u8>(segBase + HEADER_SIZE, origByte);
    if (!verifyRecordAt(activeSeg, 0)) return 0xDEAD000F;
  }

  digest = mix64(digest, postRecFp);
  digest = mix64(digest, <u64>activeOffset | (<u64>compactionsDone << 32) | (<u64>replayed << 48));
  return digest;
}
