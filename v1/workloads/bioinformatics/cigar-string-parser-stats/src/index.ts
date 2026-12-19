import "./abort";
import {
  resetStats,
  parseCigar,
  parseMdTag,
  getStat,
  getOpCode,
  getOpLen,
  computeEditDistanceNm,
  computeIdentityPerMille,
  computeQueryCoveragePerMille,
  STAT_OP_COUNT,
  STAT_REF_CONSUMED,
  STAT_QUERY_CONSUMED,
  STAT_ALIGNED_BASES,
  STAT_SOFT_CLIPPED,
  STAT_HARD_CLIPPED,
  STAT_INS_EVENTS,
  STAT_INS_BASES,
  STAT_DEL_EVENTS,
  STAT_DEL_BASES,
  STAT_INTRON_BASES,
  STAT_PAD_BASES,
  STAT_EXACT_MATCHES,
  STAT_SEQ_MISMATCHES,
  STAT_MD_REF_MATCHES,
  STAT_MD_MISMATCHES,
  STAT_MD_DEL_EVENTS,
  STAT_MD_DEL_BASES,
} from "./cigar";

@inline
function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function verifyKat(): bool {
  resetStats();
  // Case 1: soft-clipped read with 1I, 2D, 1 mismatch
  if (!parseCigar("5S10M1I5M2D8M3S")) return false;
  if (!parseMdTag("MD:Z:10A4^GT8")) return false;
  if (getStat(STAT_OP_COUNT) != 7) return false;
  if (getStat(STAT_REF_CONSUMED) != 25) return false; // 10+5+2+8
  if (getStat(STAT_QUERY_CONSUMED) != 32) return false; // 5+10+1+5+8+3
  if (getStat(STAT_ALIGNED_BASES) != 23) return false; // 10+5+8
  if (getStat(STAT_SOFT_CLIPPED) != 8) return false;
  if (getStat(STAT_INS_BASES) != 1 || getStat(STAT_DEL_BASES) != 2) return false;
  if (getStat(STAT_MD_REF_MATCHES) != 22 || getStat(STAT_MD_MISMATCHES) != 1) return false;
  if (getStat(STAT_MD_DEL_BASES) != 2) return false;
  if (computeEditDistanceNm() != 4) return false; // 1I + 2D + 1X

  // Case 2: spliced RNA-seq extended CIGAR (=, X, N, H, S)
  if (!parseCigar("15H20=1X10=100N15=5S")) return false;
  if (!parseMdTag("MD:Z:20A25")) return false;
  if (getStat(STAT_REF_CONSUMED) != 146) return false; // 20+1+10+100+15
  if (getStat(STAT_QUERY_CONSUMED) != 51) return false; // 20+1+10+15+5
  if (getStat(STAT_HARD_CLIPPED) != 15) return false;
  if (getStat(STAT_INTRON_BASES) != 100) return false;
  if (getStat(STAT_EXACT_MATCHES) != 45 || getStat(STAT_SEQ_MISMATCHES) != 1) return false;

  return true;
}

export function benchmark(): u64 {
  if (!verifyKat()) return 0xDEAD0001;

  const cigars: StaticArray<string> = [
    "150M",
    "5S10M1I5M2D8M3S",
    "15H20=1X10=100N15=5S",
    "35M1D40M2I32M12S",
    "22S78=1X45=1X3=",
    "48M1240N52M",
    "10H65M3I25M1D40M8H",
    "12S18=1X22=2I15=1D30=1X18=10S",
    "100=1X49=",
    "3S42M1D38M1I44M1D20M2S",
    "80M450N35M320N35M",
    "25H40=2X35=1I20=3D15=25H",
    "4P12M1I18M2P25M",
    "60=1X12=1X8=1I20=2D30=",
    "14S92M2I19M3D14M9S",
    "18M1D24M1I16M1D32M1I28M1D19M",
    "75=1X74=",
    "8S30=1X15=820N45=1X20=11S",
    "50M2I48M3D47M",
    "11H55=1X33=2I21=1D18=10S",
    "30M1D30M1D30M1D30M1I27M",
    "120=2X28=",
    "6S44M3I40M2D42M15S",
    "20=1X19=1X18=1I40=2D35=1X14=",
  ];

  const mdTags: StaticArray<string> = [
    "MD:Z:150",
    "MD:Z:10A4^GT8",
    "MD:Z:20A25",
    "MD:Z:12C22^T72",
    "MD:Z:78G45A3",
    "MD:Z:41T58",
    "MD:Z:65T24^A40",
    "MD:Z:18C37^G48T18",
    "MD:Z:100G49",
    "MD:Z:42^C82^A20",
    "MD:Z:150",
    "MD:Z:40AT55^GCA15",
    "MD:Z:55",
    "MD:Z:60G12C28^TT30",
    "MD:Z:50A60^ACG14",
    "MD:Z:18^T40^C60^G19",
    "MD:Z:75C74",
    "MD:Z:30A60G20",
    "MD:Z:98^TTC47",
    "MD:Z:55G54^A18",
    "MD:Z:30^A30^C30^G57",
    "MD:Z:120GT28",
    "MD:Z:40T43^GG42",
    "MD:Z:20A19C58^TT35A14",
  ];

  let h: u64 = 14695981039346656037;
  const count = cigars.length;

  for (let pass: i32 = 0; pass < 32; pass++) {
    for (let idx: i32 = 0; idx < count; idx++) {
      if (!parseCigar(unchecked(cigars[idx]))) return 0xDEAD0002;
      if (!parseMdTag(unchecked(mdTags[idx]))) return 0xDEAD0003;

      const ops = <i32>getStat(STAT_OP_COUNT);
      for (let k: i32 = 0; k < ops; k++) {
        h = fnv64(h, <u64>getOpCode(k));
        h = fnv64(h, <u64>getOpLen(k));
      }

      h = fnv64(h, <u64>getStat(STAT_REF_CONSUMED));
      h = fnv64(h, <u64>getStat(STAT_QUERY_CONSUMED));
      h = fnv64(h, <u64>getStat(STAT_ALIGNED_BASES));
      h = fnv64(h, <u64>getStat(STAT_SOFT_CLIPPED));
      h = fnv64(h, <u64>getStat(STAT_HARD_CLIPPED));
      h = fnv64(h, <u64>getStat(STAT_INS_EVENTS));
      h = fnv64(h, <u64>getStat(STAT_INS_BASES));
      h = fnv64(h, <u64>getStat(STAT_DEL_EVENTS));
      h = fnv64(h, <u64>getStat(STAT_DEL_BASES));
      h = fnv64(h, <u64>getStat(STAT_INTRON_BASES));
      h = fnv64(h, <u64>getStat(STAT_PAD_BASES));
      h = fnv64(h, <u64>getStat(STAT_EXACT_MATCHES));
      h = fnv64(h, <u64>getStat(STAT_SEQ_MISMATCHES));
      h = fnv64(h, <u64>getStat(STAT_MD_REF_MATCHES));
      h = fnv64(h, <u64>getStat(STAT_MD_MISMATCHES));
      h = fnv64(h, <u64>getStat(STAT_MD_DEL_EVENTS));
      h = fnv64(h, <u64>getStat(STAT_MD_DEL_BASES));
      h = fnv64(h, <u64>computeEditDistanceNm());
      h = fnv64(h, <u64>computeIdentityPerMille());
      h = fnv64(h, <u64>computeQueryCoveragePerMille());
    }
  }

  return h;
}
