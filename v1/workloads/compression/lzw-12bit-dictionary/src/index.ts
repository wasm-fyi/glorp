import { generateLzwCorpus } from "./corpus";
import { lzwDecompress } from "./lzw_decoder";
import { lastClearCount, lastDictInserts, lzwCompress } from "./lzw_encoder";

const INPUT_CAP: i32 = 28672;
const COMP_CAP: i32 = 40960;

const INPUT_PTR: usize = memory.data(INPUT_CAP);
const COMP_PTR: usize = memory.data(COMP_CAP);
const DECOMP_PTR: usize = memory.data(INPUT_CAP);

function crc32Update(crc: u32, ptr: usize, len: i32): u32 {
  let c: u32 = ~crc;
  for (let i: i32 = 0; i < len; i++) {
    c ^= <u32>load<u8>(ptr + <usize>i);
    for (let bit: i32 = 0; bit < 8; bit++) {
      const mask: u32 = 0 - (c & 1);
      c = (c >>> 1) ^ (0xEDB88320 & mask);
    }
  }
  return ~c;
}

function fnv1aUpdate(hash: u64, ptr: usize, len: i32): u64 {
  let h: u64 = hash;
  for (let i: i32 = 0; i < len; i++) {
    h ^= <u64>load<u8>(ptr + <usize>i);
    h *= 1099511628211;
  }
  return h;
}

export function benchmark(): u64 {
  let compCrc: u32 = 0;
  let decompCrc: u32 = 0;
  let compFnv: u64 = 14695981039346656037;
  let decompFnv: u64 = 14695981039346656037;
  let totalIn: u64 = 0;
  let totalComp: u64 = 0;
  let metaAcc: u64 = 0;

  for (let p: i32 = 0; p < 4; p++) {
    const cap: i32 = p == 0 ? 8192 : p == 1 ? 24576 : p == 2 ? 14336 : 18432;
    const inLen: i32 = generateLzwCorpus(INPUT_PTR, cap, p);
    const compLen: i32 = lzwCompress(INPUT_PTR, inLen, COMP_PTR, COMP_CAP);
    if (compLen <= 0) {
      return 0xDEAD000100000000 | <u64><u32>p;
    }

    for (let i: i32 = 0; i < inLen; i++) {
      store<u8>(DECOMP_PTR + <usize>i, 0x77);
    }

    const decLen: i32 = lzwDecompress(COMP_PTR, compLen, DECOMP_PTR, INPUT_CAP);
    if (decLen != inLen) {
      return 0xDEAD000200000000 | (<u64><u32>p << 16) | <u64><u32>decLen;
    }

    for (let i: i32 = 0; i < inLen; i++) {
      if (load<u8>(DECOMP_PTR + <usize>i) != load<u8>(INPUT_PTR + <usize>i)) {
        return 0xDEAD000300000000 | (<u64><u32>p << 16) | <u64><u32>i;
      }
    }

    compCrc = crc32Update(compCrc, COMP_PTR, compLen);
    decompCrc = crc32Update(decompCrc, DECOMP_PTR, inLen);
    compFnv = fnv1aUpdate(compFnv, COMP_PTR, compLen);
    decompFnv = fnv1aUpdate(decompFnv, DECOMP_PTR, inLen);

    totalIn += <u64><u32>inLen;
    totalComp += <u64><u32>compLen;
    metaAcc += (<u64>lastClearCount << 24) ^ <u64>lastDictInserts;
  }

  let digest: u64 = compFnv ^ ((decompFnv << 17) | (decompFnv >>> 47));
  digest ^= (<u64>compCrc << 32) | <u64>decompCrc;
  digest ^= (totalComp << 21) ^ (totalIn << 3) ^ metaAcc;
  return digest;
}
