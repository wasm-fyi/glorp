import "./abort";
import { BASE_COUNTS_PTR, PHRED_BINS, PHRED_HIST_PTR, profileFastqSimd, QC_SUMMARY_PTR } from "./fastq_simd";

const NUM_READS: i32 = 220;
const READ_LEN: i32 = 150;
// ~330 bytes per 4-line FASTQ record -> 80 KiB static buffer
const FASTQ_BUF_CAP: i32 = 81920;
const FASTQ_BUF: usize = memory.data(FASTQ_BUF_CAP);
const BASES_ASCII: usize = memory.data<u8>([65, 67, 71, 84, 78]); // "ACGTN"

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

@inline
function splitMix64(s: u64): u64 {
  let z = s + 0x9e3779b97f4a7c15;
  z = (z ^ (z >> 30)) * 0xbf58476d1ce4e5b9;
  z = (z ^ (z >> 27)) * 0x94d049bb133111eb;
  return z ^ (z >> 31);
}

function synthFastqStream(): i32 {
  let pos: i32 = 0;
  let rng: u64 = 0xFA570051ED000001;

  for (let r: i32 = 0; r < NUM_READS; r++) {
    // "@R0000\n"
    store<u8>(FASTQ_BUF + <usize>(pos++), 64); // '@'
    store<u8>(FASTQ_BUF + <usize>(pos++), 82); // 'R'
    store<u8>(FASTQ_BUF + <usize>(pos++), <u8>(48 + (r / 100) % 10));
    store<u8>(FASTQ_BUF + <usize>(pos++), <u8>(48 + (r / 10) % 10));
    store<u8>(FASTQ_BUF + <usize>(pos++), <u8>(48 + r % 10));
    store<u8>(FASTQ_BUF + <usize>(pos++), 10);

    const hasPolyG = (r % 8) == 3;
    const polyGTailStart = READ_LEN - (12 + (r % 11));

    // Sequence line
    for (let i: i32 = 0; i < READ_LEN; i++) {
      rng = splitMix64(rng);
      let b: u8 = load<u8>(BASES_ASCII + <usize>(rng & 3));
      if ((rng & 127) == 0) {
        b = 78; // 'N'
      }
      if (hasPolyG && i >= polyGTailStart) {
        b = 71; // NovaSeq poly-G dark-cycle artifact
      }
      store<u8>(FASTQ_BUF + <usize>(pos++), b);
    }
    store<u8>(FASTQ_BUF + <usize>(pos++), 10);

    // Plus line "+\n"
    store<u8>(FASTQ_BUF + <usize>(pos++), 43);
    store<u8>(FASTQ_BUF + <usize>(pos++), 10);

    // Quality line (Phred+33): cycle decay near 3' end, high Q during poly-G artifact
    for (let i: i32 = 0; i < READ_LEN; i++) {
      rng = splitMix64(rng);
      let q: i32 = 36 - (i / 14) - <i32>(rng & 7);
      if (hasPolyG && i >= polyGTailStart) {
        q = 38; // NovaSeq assigns high Q38 to poly-G calls
      }
      if (q < 2) q = 2;
      if (q > 41) q = 41;
      store<u8>(FASTQ_BUF + <usize>(pos++), <u8>(q + 33));
    }
    store<u8>(FASTQ_BUF + <usize>(pos++), 10);
  }
  return pos;
}

export function benchmark(): u64 {
  const streamLen = synthFastqStream();
  profileFastqSimd(FASTQ_BUF, streamLen);

  let h: u64 = 14695981039346656037;
  for (let i: i32 = 0; i < 5; i++) {
    h = fnv64(h, <u64>load<u32>(BASE_COUNTS_PTR + (<usize>i << 2)));
  }
  for (let i: i32 = 0; i < 8; i++) {
    h = fnv64(h, <u64>load<u32>(QC_SUMMARY_PTR + (<usize>i << 2)));
  }
  for (let i: i32 = 0; i < PHRED_BINS; i++) {
    const c = load<u32>(PHRED_HIST_PTR + (<usize>i << 2));
    if (c != 0) {
      h = fnv64(h, (<u64>i << 32) | <u64>c);
    }
  }
  return h;
}
