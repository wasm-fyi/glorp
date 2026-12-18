import { initDmc, predictP0, totalClones, totalResets, updateDmc } from "./dmc";
import {
  decodeBit,
  encodeBit,
  finishEncode,
  readEncodedByte,
  startDecode,
  startEncode
} from "./arith";

const SRC_CAP: u32 = 8192;
const srcBuf = memory.data(SRC_CAP);
const decBuf = memory.data(SRC_CAP);

@inline
function fnv64Byte(h: u64, b: u8): u64 {
  return (h ^ <u64>b) * 1099511628211;
}

@inline
function fnv64U32(h: u64, v: u32): u64 {
  return (h ^ <u64>v) * 1099511628211;
}

function generateTelemetryCorpus(len: u32): void {
  // Structured ASCII telemetry packets with high bit-level Markov predictability
  const tmpl = "{\"id\":0000,\"node\":\"gw-0\",\"ok\":true,\"temp\":24.5,\"load\":0.12}\n";
  const tlen = <u32>tmpl.length;
  let pos: u32 = 0;
  let seq: u32 = 17;
  while (pos < len) {
    for (let i: u32 = 0; i < tlen && pos < len; i++) {
      let ch = <u8>tmpl.charCodeAt(i);
      if (i >= 6 && i <= 9) {
        const d = (seq / (i == 6 ? 1000 : i == 7 ? 100 : i == 8 ? 10 : 1)) % 10;
        ch = <u8>(48 + d);
      } else if (i == 22) {
        ch = <u8>(48 + (seq & 7));
      } else if (i == 42) {
        ch = <u8>(48 + ((seq * 3) % 10));
      } else if (i == 54) {
        ch = <u8>(48 + ((seq * 7) % 10));
      }
      store<u8>(srcBuf + pos, ch);
      pos++;
    }
    seq++;
  }
}

function generateBitMarkovCorpus(len: u32): void {
  // Correlated binary state-machine stream with bursty bit patterns and periodic headers
  let state: u32 = 0xACE1;
  for (let i: u32 = 0; i < len; i++) {
    if ((i & 31) == 0) {
      store<u8>(srcBuf + i, 0xAA);
    } else if ((i & 31) == 1) {
      store<u8>(srcBuf + i, 0x55);
    } else {
      state = (state * 1664525 + 1013904223) & 0xFFFFFFFF;
      const sel = (state >> 28) & 15;
      const b: u8 = sel < 10 ? 0x30 : (sel < 13 ? 0x31 : <u8>(0x20 | (state & 0x0F)));
      store<u8>(srcBuf + i, b);
    }
  }
}

function runRoundTrip(len: u32, hashAcc: u64): u64 {
  initDmc();
  startEncode();
  for (let i: u32 = 0; i < len; i++) {
    const byteVal = <u32>load<u8>(srcBuf + i);
    for (let b: i32 = 7; b >= 0; b--) {
      const bit = (byteVal >> b) & 1;
      const p0 = predictP0();
      encodeBit(bit, p0);
      updateDmc(bit);
    }
  }
  const compLen = finishEncode();
  const encClones = totalClones;
  const encResets = totalResets;

  initDmc();
  startDecode(compLen);
  let mismatch: u32 = 0;
  for (let i: u32 = 0; i < len; i++) {
    let outByte: u32 = 0;
    for (let b: i32 = 7; b >= 0; b--) {
      const p0 = predictP0();
      const bit = decodeBit(p0);
      updateDmc(bit);
      outByte = (outByte << 1) | bit;
    }
    store<u8>(decBuf + i, <u8>outByte);
    if (<u8>outByte != load<u8>(srcBuf + i)) {
      mismatch++;
    }
  }

  if (mismatch != 0 || encClones == 0 || compLen >= len) {
    unreachable();
  }

  let h = hashAcc;
  h = fnv64U32(h, compLen);
  h = fnv64U32(h, encClones);
  h = fnv64U32(h, encResets);
  h = fnv64U32(h, mismatch);
  for (let i: u32 = 0; i < compLen; i++) {
    h = fnv64Byte(h, readEncodedByte(i));
  }
  for (let i: u32 = 0; i < len; i++) {
    h = fnv64Byte(h, load<u8>(decBuf + i));
  }
  return h;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  generateTelemetryCorpus(4096);
  h = runRoundTrip(4096, h);

  generateBitMarkovCorpus(4096);
  h = runRoundTrip(4096, h);

  return h;
}
