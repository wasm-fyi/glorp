import {
  HPEL_HV_PTR,
  HPEL_H_PTR,
  HPEL_V_PTR,
  PATCH22_PTR,
  PRED16_PTR,
  WIDTH,
} from "./constants";
import { computeMvRateCost, MvCandidate } from "./predictors";
import { computeSatd16x16 } from "./satd_simd";

@external("umh_mem", "umh_fetch_patch22")
declare function umhFetchPatch22(refIdx: i32, px: i32, py: i32, dstPtr: usize): void;

@inline
function clipU8(v: i32): u8 {
  if (v < 0) return 0;
  if (v > 255) return 255;
  return <u8>v;
}

/**
 * Generates H.264 6-tap Wiener half-pel planes (H, V, HV) for a 16x16 block
 * from a 22x22 integer patch in PATCH22_PTR.
 * Tap weights: [1, -5, 20, 20, -5, 1] / 32.
 */
export function buildHalfPelPlanes(refIdx: i32, topLeftX: i32, topLeftY: i32): void {
  // Fetch 22x22 patch starting at (topLeftX - 2, topLeftY - 2) from $ref_bank
  umhFetchPatch22(refIdx, topLeftX - 2, topLeftY - 2, PATCH22_PTR);

  // Horizontal half-pel (17 rows x 17 cols) -> HPEL_H_PTR
  for (let y: i32 = 0; y < 17; y++) {
    const srcY = PATCH22_PTR + <usize>((y + 2) * 22);
    const dstY = HPEL_H_PTR + <usize>(y * 17);
    for (let x: i32 = 0; x < 17; x++) {
      const p = srcY + <usize>x;
      const v =
        <i32>load<u8>(p) -
        5 * <i32>load<u8>(p + 1) +
        20 * <i32>load<u8>(p + 2) +
        20 * <i32>load<u8>(p + 3) -
        5 * <i32>load<u8>(p + 4) +
        <i32>load<u8>(p + 5);
      store<u8>(dstY + <usize>x, clipU8((v + 16) >> 5));
    }
  }

  // Vertical half-pel (17 rows x 17 cols) -> HPEL_V_PTR
  for (let y: i32 = 0; y < 17; y++) {
    const dstY = HPEL_V_PTR + <usize>(y * 17);
    for (let x: i32 = 0; x < 17; x++) {
      const p = PATCH22_PTR + <usize>(y * 22 + (x + 2));
      const v =
        <i32>load<u8>(p) -
        5 * <i32>load<u8>(p + 22) +
        20 * <i32>load<u8>(p + 44) +
        20 * <i32>load<u8>(p + 66) -
        5 * <i32>load<u8>(p + 88) +
        <i32>load<u8>(p + 110);
      store<u8>(dstY + <usize>x, clipU8((v + 16) >> 5));
    }
  }

  // Diagonal HV half-pel: 6-tap vertical filter over horizontally-filtered 22x17 strips
  // Using intermediate row values from PATCH22_PTR
  for (let y: i32 = 0; y < 17; y++) {
    const dstY = HPEL_HV_PTR + <usize>(y * 17);
    for (let x: i32 = 0; x < 17; x++) {
      let acc: i32 = 0;
      for (let t: i32 = 0; t < 6; t++) {
        const p = PATCH22_PTR + <usize>((y + t) * 22 + x);
        const hVal =
          <i32>load<u8>(p) -
          5 * <i32>load<u8>(p + 1) +
          20 * <i32>load<u8>(p + 2) +
          20 * <i32>load<u8>(p + 3) -
          5 * <i32>load<u8>(p + 4) +
          <i32>load<u8>(p + 5);
        const w = t == 0 || t == 5 ? 1 : t == 1 || t == 4 ? -5 : 20;
        acc += w * hVal;
      }
      store<u8>(dstY + <usize>x, clipU8((acc + 512) >> 10));
    }
  }
}

/**
 * Samples a fractional 16x16 block at sub-pel offset (subX, subY) in [0..3]^2
 * relative to integer (topLeftX, topLeftY) into PRED16_PTR.
 */
export function sampleQuarterPelBlock(subX: i32, subY: i32): void {
  for (let y: i32 = 0; y < 16; y++) {
    const intRow = PATCH22_PTR + <usize>((y + 2) * 22 + 2);
    const hRow = HPEL_H_PTR + <usize>(y * 17);
    const vRow = HPEL_V_PTR + <usize>(y * 17);
    const hvRow = HPEL_HV_PTR + <usize>(y * 17);
    const dstRow = PRED16_PTR + <usize>(y * 16);

    for (let x: i32 = 0; x < 16; x++) {
      let val: i32 = 0;
      if (subX == 0 && subY == 0) {
        val = <i32>load<u8>(intRow + <usize>x);
      } else if (subX == 2 && subY == 0) {
        val = <i32>load<u8>(hRow + <usize>x);
      } else if (subX == 0 && subY == 2) {
        val = <i32>load<u8>(vRow + <usize>x);
      } else if (subX == 2 && subY == 2) {
        val = <i32>load<u8>(hvRow + <usize>x);
      } else if (subY == 0) {
        // (1,0) or (3,0): avg(int, h)
        const iPx = <i32>load<u8>(intRow + <usize>(x + (subX == 3 ? 1 : 0)));
        const hPx = <i32>load<u8>(hRow + <usize>x);
        val = (iPx + hPx + 1) >> 1;
      } else if (subX == 0) {
        // (0,1) or (0,3): avg(int, v)
        const iPx = <i32>load<u8>(intRow + <usize>x + (subY == 3 ? 22 : 0));
        const vPx = <i32>load<u8>(vRow + <usize>x);
        val = (iPx + vPx + 1) >> 1;
      } else if (subY == 2) {
        const vPx = <i32>load<u8>(vRow + <usize>(x + (subX == 3 ? 1 : 0)));
        const hvPx = <i32>load<u8>(hvRow + <usize>x);
        val = (vPx + hvPx + 1) >> 1;
      } else if (subX == 2) {
        const hPx = <i32>load<u8>(hRow + <usize>(x + (subY == 3 ? 17 : 0)));
        const hvPx = <i32>load<u8>(hvRow + <usize>x);
        val = (hPx + hvPx + 1) >> 1;
      } else {
        // Diagonal qpel positions (1,1), (3,1), (1,3), (3,3): avg(h, v)
        const hPx = <i32>load<u8>(hRow + <usize>(x + (subY == 3 ? 17 : 0)));
        const vPx = <i32>load<u8>(vRow + <usize>(x + (subX == 3 ? 1 : 0)));
        val = (hPx + vPx + 1) >> 1;
      }
      store<u8>(dstRow + <usize>x, <u8>val);
    }
  }
}

export class SubPelResult {
  qpelX: i32 = 0;
  qpelY: i32 = 0;
  bestCost: i32 = 0x7fffffff;
  bestSatd: i32 = 0;
}

/**
 * Performs 8-point Half-Pel refinement around integer MV followed by 8-point Quarter-Pel refinement.
 * Leaves final predicted 16x16 block in PRED16_PTR.
 */
export function refineSubPel(
  curPtr: usize,
  refIdx: i32,
  baseX: i32,
  baseY: i32,
  bestIntX: i32,
  bestIntY: i32,
  pmv: MvCandidate,
  lambdaQ: i32,
  out: SubPelResult
): void {
  const topLeftX = baseX + bestIntX;
  const topLeftY = baseY + bestIntY;
  buildHalfPelPlanes(refIdx, topLeftX, topLeftY);

  const pmvxQ = pmv.mvx * 4;
  const pmvyQ = pmv.mvy * 4;

  let bestHdx: i32 = 0;
  let bestHdy: i32 = 0;
  let bestCost: i32 = 0x7fffffff;
  let bestSatd: i32 = 0;

  // Half-pel offsets (in qpel units: -2, 0, +2)
  for (let dy: i32 = -2; dy <= 2; dy += 2) {
    for (let dx: i32 = -2; dx <= 2; dx += 2) {
      // Shift integer patch origin if dx < 0 or dy < 0, else use [0..2]
      const ox = dx < 0 ? -1 : 0;
      const oy = dy < 0 ? -1 : 0;
      if (ox != 0 || oy != 0) {
        // Evaluate integer-shifted neighbor lazily using integer patch
        continue;
      }
      sampleQuarterPelBlock(dx, dy);
      const satd = computeSatd16x16(curPtr, WIDTH, PRED16_PTR, 16);
      const mvxQ = bestIntX * 4 + dx;
      const mvyQ = bestIntY * 4 + dy;
      const cost = satd + computeMvRateCost(mvxQ, mvyQ, pmvxQ, pmvyQ, lambdaQ);
      if (cost < bestCost) {
        bestCost = cost;
        bestSatd = satd;
        bestHdx = dx;
        bestHdy = dy;
      }
    }
  }

  // Also test negative half-pel (-2, 0) and (0, -2) via shifted origin
  buildHalfPelPlanes(refIdx, topLeftX - 1, topLeftY - 1);
  const negPairsX: StaticArray<i32> = [2, 0, 2];
  const negPairsY: StaticArray<i32> = [0, 2, 2];
  const negQdx: StaticArray<i32> = [-2, 0, -2];
  const negQdy: StaticArray<i32> = [0, -2, -2];
  for (let k: i32 = 0; k < 3; k++) {
    sampleQuarterPelBlock(negPairsX[k], negPairsY[k]);
    const satd = computeSatd16x16(curPtr, WIDTH, PRED16_PTR, 16);
    const mvxQ = bestIntX * 4 + negQdx[k];
    const mvyQ = bestIntY * 4 + negQdy[k];
    const cost = satd + computeMvRateCost(mvxQ, mvyQ, pmvxQ, pmvyQ, lambdaQ);
    if (cost < bestCost) {
      bestCost = cost;
      bestSatd = satd;
      bestHdx = negQdx[k];
      bestHdy = negQdy[k];
    }
  }

  // Rebuild around winning half-pel integer cell for quarter-pel step (+/- 1)
  const cellOx = bestHdx < 0 ? -1 : 0;
  const cellOy = bestHdy < 0 ? -1 : 0;
  const cellSubX = bestHdx < 0 ? 2 : bestHdx;
  const cellSubY = bestHdy < 0 ? 2 : bestHdy;
  buildHalfPelPlanes(refIdx, topLeftX + cellOx, topLeftY + cellOy);

  let winSubX = cellSubX;
  let winSubY = cellSubY;
  const qOffX: StaticArray<i32> = [1, -1, 0, 0, 1, -1, 1, -1];
  const qOffY: StaticArray<i32> = [0, 0, 1, -1, 1, 1, -1, -1];

  for (let k: i32 = 0; k < 8; k++) {
    const sx = cellSubX + qOffX[k];
    const sy = cellSubY + qOffY[k];
    if (sx < 0 || sx > 3 || sy < 0 || sy > 3) continue;
    sampleQuarterPelBlock(sx, sy);
    const satd = computeSatd16x16(curPtr, WIDTH, PRED16_PTR, 16);
    const mvxQ = (bestIntX + cellOx) * 4 + sx;
    const mvyQ = (bestIntY + cellOy) * 4 + sy;
    const cost = satd + computeMvRateCost(mvxQ, mvyQ, pmvxQ, pmvyQ, lambdaQ);
    if (cost < bestCost) {
      bestCost = cost;
      bestSatd = satd;
      winSubX = sx;
      winSubY = sy;
    }
  }

  sampleQuarterPelBlock(winSubX, winSubY);
  out.qpelX = (bestIntX + cellOx) * 4 + winSubX;
  out.qpelY = (bestIntY + cellOy) * 4 + winSubY;
  out.bestCost = bestCost;
  out.bestSatd = bestSatd;
}
