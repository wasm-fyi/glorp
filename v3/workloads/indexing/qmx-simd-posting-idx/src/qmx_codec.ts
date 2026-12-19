import {
  MODE_BITS,
  MODE_ROWS,
  MODE_INTS,
  MODE_MASK,
  SWZ_8BIT_ROW0,
  SWZ_8BIT_ROW1,
  SWZ_8BIT_ROW2,
  SWZ_8BIT_ROW3,
} from "./qmx_tables";

// Encode `count` non-negative u32 integers (deltas or frequencies) into QMX format:
//   - Selector stream: 4-bit nibbles packed 2 per byte at `selBuf`
//   - Payload stream: 16-byte aligned 128-bit words at `wordBuf`
// Returns packed (numSelectors << 32) | numWords.
export function qmxEncode(
  srcPtr: usize,
  count: i32,
  selBuf: usize,
  wordBuf: usize
): u64 {
  let pos: i32 = 0;
  let selIdx: i32 = 0;
  let wordIdx: i32 = 0;

  while (pos < count) {
    const rem = count - pos;

    // Check run-of-ones selector (mode 10: 16 consecutive 1s, zero payload words!)
    if (rem >= 16) {
      let allOnes = true;
      for (let k: i32 = 0; k < 16; k++) {
        if (load<u32>(srcPtr + <usize>(pos + k) * 4) != 1) {
          allOnes = false;
          break;
        }
      }
      if (allOnes) {
        writeSelector(selBuf, selIdx++, 10);
        pos += 16;
        continue;
      }
    }

    // Pick tightest mode m in 0..9 whose (ints <= rem) or smallest tail mode
    let chosenMode: i32 = 9; // fallback 4x32b
    for (let m: i32 = 0; m <= 9; m++) {
      const nInts = <i32>load<u8>(MODE_INTS + <usize>m);
      const take = rem < nInts ? rem : nInts;
      if (rem < 4 && m < 9) continue;
      if (rem >= 4 && take < 4) continue;
      const mask = load<u32>(MODE_MASK + <usize>m * 4);
      let fits = true;
      for (let k: i32 = 0; k < take; k++) {
        if (load<u32>(srcPtr + <usize>(pos + k) * 4) > mask) {
          fits = false;
          break;
        }
      }
      if (fits) {
        chosenMode = m;
        break;
      }
    }

    const bits = <i32>load<u8>(MODE_BITS + <usize>chosenMode);
    const rows = <i32>load<u8>(MODE_ROWS + <usize>chosenMode);
    const nInts = <i32>load<u8>(MODE_INTS + <usize>chosenMode);

    writeSelector(selBuf, selIdx++, chosenMode);

    const wPtr = wordBuf + <usize>wordIdx * 16;
    store<u32>(wPtr + 0, 0);
    store<u32>(wPtr + 4, 0);
    store<u32>(wPtr + 8, 0);
    store<u32>(wPtr + 12, 0);

    for (let r: i32 = 0; r < rows; r++) {
      const shift = r * bits;
      for (let lane: i32 = 0; lane < 4; lane++) {
        const idx = pos + r * 4 + lane;
        const val = idx < count ? load<u32>(srcPtr + <usize>idx * 4) : 0;
        const cur = load<u32>(wPtr + <usize>lane * 4);
        store<u32>(wPtr + <usize>lane * 4, cur | (val << shift));
      }
    }

    wordIdx++;
    pos += nInts;
  }

  return (<u64>selIdx << 32) | <u64>wordIdx;
}

@inline
function writeSelector(selBuf: usize, idx: i32, mode: i32): void {
  const byteIdx = idx >> 1;
  if ((idx & 1) == 0) {
    store<u8>(selBuf + <usize>byteIdx, <u8>(mode & 0x0f));
  } else {
    const prev = load<u8>(selBuf + <usize>byteIdx);
    store<u8>(selBuf + <usize>byteIdx, prev | <u8>((mode & 0x0f) << 4));
  }
}

@inline
function readSelector(selBuf: usize, idx: i32): i32 {
  const b = <i32>load<u8>(selBuf + <usize>(idx >> 1));
  return (idx & 1) == 0 ? b & 0x0f : (b >> 4) & 0x0f;
}

/**
 * Decode QMX stream directly into 32-bit integer registers/output buffer using
 * SIMD128 shifts/masks and Wasm 3.0 relaxed-SIMD (i8x16.relaxed_swizzle +
 * i32x4.relaxed_laneselect). Also optionally performs SIMD delta prefix-sum.
 */
export function qmxDecodeSimd(
  selBuf: usize,
  numSelectors: i32,
  wordBuf: usize,
  outBuf: usize,
  expectedCount: i32
): i32 {
  let outPos: i32 = 0;
  let wordIdx: i32 = 0;

  const vZero = i32x4.splat(0);
  const vOnes = i32x4.splat(1);
  const vMask8 = i32x4.splat(0xff);
  const vSwz0 = v128.load(SWZ_8BIT_ROW0);
  const vSwz1 = v128.load(SWZ_8BIT_ROW1);
  const vSwz2 = v128.load(SWZ_8BIT_ROW2);
  const vSwz3 = v128.load(SWZ_8BIT_ROW3);

  for (let s: i32 = 0; s < numSelectors; s++) {
    const mode = readSelector(selBuf, s);

    if (mode == 10) {
      // Zero-payload 16 x delta=1 run
      for (let r: i32 = 0; r < 4; r++) {
        v128.store(outBuf + <usize>(outPos + r * 4) * 4, vOnes);
      }
      outPos += 16;
      continue;
    }

    const vWord = v128.load(wordBuf + <usize>wordIdx * 16);
    wordIdx++;

    if (mode == 6) {
      // Fast 16 x 8-bit decode via Wasm 3.0 i8x16.relaxed_swizzle + relaxed_laneselect
      const r0 = i32x4.relaxed_laneselect(i8x16.relaxed_swizzle(vWord, vSwz0), vZero, vMask8);
      const r1 = i32x4.relaxed_laneselect(i8x16.relaxed_swizzle(vWord, vSwz1), vZero, vMask8);
      const r2 = i32x4.relaxed_laneselect(i8x16.relaxed_swizzle(vWord, vSwz2), vZero, vMask8);
      const r3 = i32x4.relaxed_laneselect(i8x16.relaxed_swizzle(vWord, vSwz3), vZero, vMask8);
      v128.store(outBuf + <usize>(outPos + 0) * 4, r0);
      v128.store(outBuf + <usize>(outPos + 4) * 4, r1);
      v128.store(outBuf + <usize>(outPos + 8) * 4, r2);
      v128.store(outBuf + <usize>(outPos + 12) * 4, r3);
      outPos += 16;
      continue;
    }

    const bits = <i32>load<u8>(MODE_BITS + <usize>mode);
    const rows = <i32>load<u8>(MODE_ROWS + <usize>mode);
    const maskVal = load<u32>(MODE_MASK + <usize>mode * 4);
    const vMask = i32x4.splat(<i32>maskVal);

    let vShift = vWord;
    for (let r: i32 = 0; r < rows; r++) {
      // Canonical 0/maskVal selection via relaxed_laneselect
      const decoded = i32x4.relaxed_laneselect(vShift, vZero, vMask);
      v128.store(outBuf + <usize>(outPos + r * 4) * 4, decoded);
      vShift = i32x4.shr_u(vShift, <u32>bits);
    }
    outPos += rows * 4;
  }

  return outPos >= expectedCount ? expectedCount : outPos;
}

/**
 * SIMD prefix-sum reconstruction + relaxed-SIMD BM25 quantized scoring over
 * decoded delta-gap docIDs and term frequencies.
 */
export function qmxReconstructAndScoreSimd(
  deltasBuf: usize,
  freqsBuf: usize,
  docOutBuf: usize,
  count: i32,
  idfWeight: i32
): u64 {
  let prevDoc: u32 = 0;
  let scoreAcc: u64 = 0;
  const vIdf = i32x4.splat(idfWeight);
  const vZero = i32x4.splat(0);
  const vSat = i32x4.splat(15);

  let i: i32 = 0;
  while (i + 4 <= count) {
    // 4-lane prefix sum in registers
    const d0 = load<u32>(deltasBuf + <usize>(i + 0) * 4);
    const d1 = load<u32>(deltasBuf + <usize>(i + 1) * 4);
    const d2 = load<u32>(deltasBuf + <usize>(i + 2) * 4);
    const d3 = load<u32>(deltasBuf + <usize>(i + 3) * 4);
    const doc0 = prevDoc + d0;
    const doc1 = doc0 + d1;
    const doc2 = doc1 + d2;
    const doc3 = doc2 + d3;
    prevDoc = doc3;

    store<u32>(docOutBuf + <usize>(i + 0) * 4, doc0);
    store<u32>(docOutBuf + <usize>(i + 1) * 4, doc1);
    store<u32>(docOutBuf + <usize>(i + 2) * 4, doc2);
    store<u32>(docOutBuf + <usize>(i + 3) * 4, doc3);

    // Clamp TF at 15 via i32x4.relaxed_laneselect and compute IDF-weighted TF contribution
    const vTf = v128.load(freqsBuf + <usize>i * 4);
    const cmp = i32x4.gt_s(vTf, vSat);
    const tfClamped = i32x4.relaxed_laneselect(vSat, vTf, cmp);
    const nzMask = i32x4.gt_s(tfClamped, vZero);
    const weighted = i32x4.relaxed_laneselect(i32x4.mul(tfClamped, vIdf), vZero, nzMask);

    scoreAcc +=
      <u64><u32>i32x4.extract_lane(weighted, 0) +
      <u64><u32>i32x4.extract_lane(weighted, 1) +
      <u64><u32>i32x4.extract_lane(weighted, 2) +
      <u64><u32>i32x4.extract_lane(weighted, 3);

    i += 4;
  }

  while (i < count) {
    prevDoc += load<u32>(deltasBuf + <usize>i * 4);
    store<u32>(docOutBuf + <usize>i * 4, prevDoc);
    let tf = <i32>load<u32>(freqsBuf + <usize>i * 4);
    if (tf > 15) tf = 15;
    if (tf > 0) scoreAcc += <u64>(tf * idfWeight);
    i++;
  }

  return scoreAcc ^ (<u64>prevDoc << 32);
}
