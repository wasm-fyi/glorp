export const PHRED_BINS: i32 = 94;
export const PHRED_HIST_PTR: usize = memory.data(PHRED_BINS * 4);
export const BASE_COUNTS_PTR: usize = memory.data(5 * 4); // A, C, G, T, N
export const QC_SUMMARY_PTR: usize = memory.data(8 * 4);  // reads, bases, q20, q30, polyG_reads, polyG_bases, qualSum, minQual

/// SIMD128 16-byte FASTQ base counter (A/C/G/T/N), Phred+33 94-bin histogram,
/// Q20/Q30 tracker, and NovaSeq 3' poly-G tail artifact detector.
export function profileFastqSimd(bufPtr: usize, bufLen: i32): void {
  const zero = i32x4.splat(0);
  for (let i: i32 = 0; i < PHRED_BINS; i += 4) {
    v128.store(PHRED_HIST_PTR + (<usize>i << 2), zero);
  }
  for (let i: i32 = 0; i < 5; i++) {
    store<i32>(BASE_COUNTS_PTR + (<usize>i << 2), 0);
  }
  v128.store(QC_SUMMARY_PTR, zero);
  v128.store(QC_SUMMARY_PTR + 16, zero);

  const vA = i8x16.splat(65); // 'A'
  const vC = i8x16.splat(67); // 'C'
  const vG = i8x16.splat(71); // 'G'
  const vT = i8x16.splat(84); // 'T'
  const vN = i8x16.splat(78); // 'N'
  const v33 = i8x16.splat(33); // Phred+33 offset
  const v20 = i8x16.splat(20);
  const v30 = i8x16.splat(30);

  let cntA: i32 = 0;
  let cntC: i32 = 0;
  let cntG: i32 = 0;
  let cntT: i32 = 0;
  let cntN: i32 = 0;
  let totalReads: i32 = 0;
  let totalBases: i32 = 0;
  let q20Bases: i32 = 0;
  let q30Bases: i32 = 0;
  let polyGReads: i32 = 0;
  let polyGBases: i32 = 0;
  let qualSum: i32 = 0;
  let minQual: i32 = 93;

  let pos: i32 = 0;
  while (pos < bufLen) {
    // Line 1: @header\n
    while (pos < bufLen && load<u8>(bufPtr + <usize>pos) != 10) pos++;
    pos++;
    if (pos >= bufLen) break;

    // Line 2: sequence\n
    const seqStart = pos;
    while (pos < bufLen && load<u8>(bufPtr + <usize>pos) != 10) pos++;
    const seqLen = pos - seqStart;
    pos++;

    // Line 3: +\n
    while (pos < bufLen && load<u8>(bufPtr + <usize>pos) != 10) pos++;
    pos++;

    // Line 4: quality\n
    const qualStart = pos;
    while (pos < bufLen && load<u8>(bufPtr + <usize>pos) != 10) pos++;
    const qualLen = pos - qualStart;
    pos++;

    if (seqLen <= 0 || qualLen != seqLen) continue;
    totalReads++;
    totalBases += seqLen;

    // SIMD128 16-byte pass over sequence bases
    let i: i32 = 0;
    for (; i + 16 <= seqLen; i += 16) {
      const sv = v128.load(bufPtr + <usize>(seqStart + i));
      cntA += popcnt<i32>(i8x16.bitmask(i8x16.eq(sv, vA)));
      cntC += popcnt<i32>(i8x16.bitmask(i8x16.eq(sv, vC)));
      cntG += popcnt<i32>(i8x16.bitmask(i8x16.eq(sv, vG)));
      cntT += popcnt<i32>(i8x16.bitmask(i8x16.eq(sv, vT)));
      cntN += popcnt<i32>(i8x16.bitmask(i8x16.eq(sv, vN)));
    }
    for (; i < seqLen; i++) {
      const b = load<u8>(bufPtr + <usize>(seqStart + i));
      if (b == 65) cntA++;
      else if (b == 67) cntC++;
      else if (b == 71) cntG++;
      else if (b == 84) cntT++;
      else if (b == 78) cntN++;
    }

    // NovaSeq 3' poly-G tail detection (check last 16 bases via SIMD128 bitmask + trailing ones)
    let tailG: i32 = 0;
    if (seqLen >= 16) {
      const tailVec = v128.load(bufPtr + <usize>(seqStart + seqLen - 16));
      const gMask = i8x16.bitmask(i8x16.eq(tailVec, vG)) & 0xFFFF;
      if (gMask == 0xFFFF) {
        // Count further back if entire 16bp suffix is G
        tailG = 16;
        let k = seqLen - 17;
        while (k >= 0 && load<u8>(bufPtr + <usize>(seqStart + k)) == 71) {
          tailG++;
          k--;
        }
      } else {
        // Count leading 1s from bit 15 down (trailing bases of the 16-byte chunk)
        let bit: i32 = 15;
        while (bit >= 0 && ((gMask >> bit) & 1) != 0) {
          tailG++;
          bit--;
        }
      }
    }
    if (tailG >= 10) {
      polyGReads++;
      polyGBases += tailG;
    }

    // SIMD128 16-byte Phred+33 Q20/Q30 pass + 94-bin histogram
    let q: i32 = 0;
    for (; q + 16 <= qualLen; q += 16) {
      const qv = i8x16.sub(v128.load(bufPtr + <usize>(qualStart + q)), v33);
      q20Bases += popcnt<i32>(i8x16.bitmask(i8x16.ge_s(qv, v20)));
      q30Bases += popcnt<i32>(i8x16.bitmask(i8x16.ge_s(qv, v30)));

      // Sign-extend lane bytes and update histogram bins
      for (let lane: i32 = 0; lane < 16; lane++) {
        let ph = <i32>load<i8>(bufPtr + <usize>(qualStart + q + lane)) - 33;
        if (ph < 0) ph = 0;
        if (ph >= PHRED_BINS) ph = PHRED_BINS - 1;
        qualSum += ph;
        if (ph < minQual) minQual = ph;
        const hp = PHRED_HIST_PTR + (<usize>ph << 2);
        store<i32>(hp, load<i32>(hp) + 1);
      }
    }
    for (; q < qualLen; q++) {
      let ph = <i32>load<i8>(bufPtr + <usize>(qualStart + q)) - 33;
      if (ph < 0) ph = 0;
      if (ph >= PHRED_BINS) ph = PHRED_BINS - 1;
      if (ph >= 20) q20Bases++;
      if (ph >= 30) q30Bases++;
      qualSum += ph;
      if (ph < minQual) minQual = ph;
      const hp = PHRED_HIST_PTR + (<usize>ph << 2);
      store<i32>(hp, load<i32>(hp) + 1);
    }
  }

  store<i32>(BASE_COUNTS_PTR + 0, cntA);
  store<i32>(BASE_COUNTS_PTR + 4, cntC);
  store<i32>(BASE_COUNTS_PTR + 8, cntG);
  store<i32>(BASE_COUNTS_PTR + 12, cntT);
  store<i32>(BASE_COUNTS_PTR + 16, cntN);

  store<i32>(QC_SUMMARY_PTR + 0, totalReads);
  store<i32>(QC_SUMMARY_PTR + 4, totalBases);
  store<i32>(QC_SUMMARY_PTR + 8, q20Bases);
  store<i32>(QC_SUMMARY_PTR + 12, q30Bases);
  store<i32>(QC_SUMMARY_PTR + 16, polyGReads);
  store<i32>(QC_SUMMARY_PTR + 20, polyGBases);
  store<i32>(QC_SUMMARY_PTR + 24, qualSum);
  store<i32>(QC_SUMMARY_PTR + 28, minQual);
}
