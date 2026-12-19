import "./abort";
import { analyzeCdsBias, buildReferenceWeights, QUANT_OUT_PTR, RSCU_PTR } from "./cai_math";
import { NUM_CODONS } from "./codon_table";

const MAX_CDS_BASES: i32 = 3600; // 1200 codons
const REF_CDS_BASES: i32 = 3000; // 1000 codons
const CDS_BUF: usize = memory.data(MAX_CDS_BASES);
const REF_BUF: usize = memory.data(REF_CDS_BASES);
const BASES_ASCII: usize = memory.data<u8>([65, 67, 71, 84]); // "ACGT"

// Preferred high-expression optimal codons (C/G-biased at wobble pos)
const OPT_3RD_BASES: usize = memory.data<u8>([
  67, 71, 67, 71, 67, 67, 67, 67,
  67, 67, 67, 67, 67, 67, 67, 67,
  67, 71, 67, 67
]);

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

function synthCdsSequence(dstPtr: usize, numCodons: i32, seed: u64, biasPct: i32): void {
  let rng = seed;
  for (let c: i32 = 0; c < numCodons; c++) {
    rng = splitMix64(rng);
    let b0 = load<u8>(BASES_ASCII + <usize>(rng & 3));
    let b1 = load<u8>(BASES_ASCII + <usize>((rng >> 4) & 3));
    let b2 = load<u8>(BASES_ASCII + <usize>((rng >> 8) & 3));

    // Avoid internal stop codons (TAA=84,65,65; TAG=84,65,71; TGA=84,71,65)
    if (b0 == 84 && ((b1 == 65 && (b2 == 65 || b2 == 71)) || (b1 == 71 && b2 == 65))) {
      b2 = 67; // TAC / TGC
    }

    // Apply translational selection codon bias at wobble position
    const roll = <i32>((rng >> 16) % 100);
    if (roll < biasPct) {
      b2 = load<u8>(OPT_3RD_BASES + <usize>(c % 20));
    }

    const off = dstPtr + <usize>(c * 3);
    store<u8>(off, b0);
    store<u8>(off + 1, b1);
    store<u8>(off + 2, b2);
  }
}

export function benchmark(): u64 {
  // 1. Build ribosomal high-expression reference codon table
  synthCdsSequence(REF_BUF, REF_CDS_BASES / 3, 0xCA1B1A5000000001, 88);
  buildReferenceWeights(REF_BUF, REF_CDS_BASES);

  let h: u64 = 14695981039346656037;

  // 2. Analyze 16 CDS genes spanning high-expression (90% bias) to neutral/AT-rich (15% bias)
  for (let g: i32 = 0; g < 16; g++) {
    const numCodons = 420 + (g % 5) * 150;
    const biasPct = 92 - g * 5;
    synthCdsSequence(CDS_BUF, numCodons, 0x5EEDCA1000000000 + <u64>g * 9973, biasPct);
    analyzeCdsBias(CDS_BUF, numCodons * 3);

    for (let k: i32 = 0; k < 4; k++) {
      h = fnv64(h, <u64>load<u32>(QUANT_OUT_PTR + (<usize>k << 2)));
    }
    // Fold top RSCU values into checksum
    for (let c: i32 = 0; c < NUM_CODONS; c += 4) {
      const r = f32x4.mul(v128.load(RSCU_PTR + (<usize>c << 2)), f32x4.splat(1000.0));
      const qi = i32x4.trunc_sat_f32x4_s(r);
      h = fnv64(h, <u64><u32>i32x4.extract_lane(qi, 0));
      h = fnv64(h, <u64><u32>i32x4.extract_lane(qi, 2));
    }
  }

  return h;
}
