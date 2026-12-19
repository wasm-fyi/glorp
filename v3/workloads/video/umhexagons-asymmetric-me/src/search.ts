import {
  DIA4_DX,
  DIA4_DY,
  HEX6_DX,
  HEX6_DY,
  MB_COLS,
  MHEX16_DX,
  MHEX16_DY,
  PAD,
  PRED16_PTR,
  SEARCH_RANGE,
  SPIRAL5_DX,
  SPIRAL5_DY,
  WIDTH,
} from "./constants";
import { refineSubPel, SubPelResult } from "./interp";
import {
  computeMedianPmv,
  computeMvRateCost,
  gatherInitialPredictors,
  MvCandidate,
  storeMbMv,
} from "./predictors";
import { writeResidualAndSse } from "./satd_simd";

@external("umh_mem", "umh_sad16x16_direct")
declare function umhSad16x16Direct(
  curPtr: usize,
  curStride: i32,
  refIdx: i32,
  rx: i32,
  ry: i32
): i32;

@external("umh_mem", "umh_check_early_exit")
declare function umhCheckEarlyExit(mode: i32, cost: i32, pmvCost: i32, lambdaQ: i32): i32;

@external("umh_mem", "umh_store_coloc_mv")
declare function umhStoreColocMv(mbIdx: i32, mvx: i32, mvy: i32, cost: i32): void;

export class MeFrameStats {
  totalCost: i64 = 0;
  totalSse: i64 = 0;
  searchPoints: i32 = 0;
  earlyExits: i32 = 0;
  fullSearchDiffSum: i64 = 0;
}

@inline
function evalIntMv(
  curPtr: usize,
  refIdx: i32,
  baseX: i32,
  baseY: i32,
  mvx: i32,
  mvy: i32,
  pmvx: i32,
  pmvy: i32,
  lambdaQ: i32
): i32 {
  const sad = umhSad16x16Direct(curPtr, WIDTH, refIdx, baseX + mvx, baseY + mvy);
  const rate = computeMvRateCost(mvx * 4, mvy * 4, pmvx * 4, pmvy * 4, lambdaQ);
  return sad + rate;
}

export function runUmHexagonSFrame(
  curFramePtr: usize,
  refIdx: i32,
  hasColoc: bool,
  lambdaQ: i32,
  policyMode: i32,
  stats: MeFrameStats
): void {
  const pmv = new MvCandidate();
  const subOut = new SubPelResult();
  const candX = new StaticArray<i32>(8);
  const candY = new StaticArray<i32>(8);

  for (let mbY: i32 = 0; mbY < 6; mbY++) {
    for (let mbX: i32 = 0; mbX < MB_COLS; mbX++) {
      const mbIdx = mbY * MB_COLS + mbX;
      const curPtr = curFramePtr + <usize>((mbY * 16) * WIDTH + mbX * 16);
      const baseX = PAD + mbX * 16;
      const baseY = PAD + mbY * 16;

      computeMedianPmv(mbX, mbY, pmv);
      const numPreds = gatherInitialPredictors(mbX, mbY, hasColoc, pmv, candX, candY);

      let bestX: i32 = pmv.mvx;
      let bestY: i32 = pmv.mvy;
      if (bestX < -SEARCH_RANGE) bestX = -SEARCH_RANGE;
      if (bestX > SEARCH_RANGE) bestX = SEARCH_RANGE;
      if (bestY < -SEARCH_RANGE) bestY = -SEARCH_RANGE;
      if (bestY > SEARCH_RANGE) bestY = SEARCH_RANGE;

      let bestCost = evalIntMv(curPtr, refIdx, baseX, baseY, bestX, bestY, pmv.mvx, pmv.mvy, lambdaQ);
      const pmvCost = bestCost;
      stats.searchPoints++;

      // Stage 1: Initial candidate predictor set
      for (let i: i32 = 1; i < numPreds; i++) {
        let cx = candX[i];
        let cy = candY[i];
        if (cx < -SEARCH_RANGE || cx > SEARCH_RANGE || cy < -SEARCH_RANGE || cy > SEARCH_RANGE) {
          continue;
        }
        const c = evalIntMv(curPtr, refIdx, baseX, baseY, cx, cy, pmv.mvx, pmv.mvy, lambdaQ);
        stats.searchPoints++;
        if (c < bestCost) {
          bestCost = c;
          bestX = cx;
          bestY = cy;
        }
      }

      // Wasm 3.0 typed-function-reference early-exit decision tree
      const exitAction = umhCheckEarlyExit(policyMode, bestCost, pmvCost, lambdaQ);
      if (exitAction == 2) {
        stats.earlyExits++;
      } else if (exitAction == 0) {
        // Stage 2: Unsymmetrical-Cross Search (wide horizontal, half-height vertical)
        const centerX = bestX;
        const centerY = bestY;
        for (let dx: i32 = -SEARCH_RANGE; dx <= SEARCH_RANGE; dx += 2) {
          if (dx == 0) continue;
          const cx = centerX + dx;
          if (cx < -SEARCH_RANGE || cx > SEARCH_RANGE) continue;
          const c = evalIntMv(curPtr, refIdx, baseX, baseY, cx, centerY, pmv.mvx, pmv.mvy, lambdaQ);
          stats.searchPoints++;
          if (c < bestCost) {
            bestCost = c;
            bestX = cx;
            bestY = centerY;
          }
        }
        const vRange = SEARCH_RANGE >> 1;
        for (let dy: i32 = -vRange; dy <= vRange; dy += 2) {
          if (dy == 0) continue;
          const cy = centerY + dy;
          if (cy < -SEARCH_RANGE || cy > SEARCH_RANGE) continue;
          const c = evalIntMv(curPtr, refIdx, baseX, baseY, centerX, cy, pmv.mvx, pmv.mvy, lambdaQ);
          stats.searchPoints++;
          if (c < bestCost) {
            bestCost = c;
            bestX = centerX;
            bestY = cy;
          }
        }

        // Stage 3a: 5x5 local spiral search around cross winner
        const sCenterX = bestX;
        const sCenterY = bestY;
        for (let k: i32 = 0; k < 24; k++) {
          const cx = sCenterX + SPIRAL5_DX[k];
          const cy = sCenterY + SPIRAL5_DY[k];
          if (cx < -SEARCH_RANGE || cx > SEARCH_RANGE || cy < -SEARCH_RANGE || cy > SEARCH_RANGE) {
            continue;
          }
          const c = evalIntMv(curPtr, refIdx, baseX, baseY, cx, cy, pmv.mvx, pmv.mvy, lambdaQ);
          stats.searchPoints++;
          if (c < bestCost) {
            bestCost = c;
            bestX = cx;
            bestY = cy;
          }
        }

        // Stage 3b: Uneven Multi-Hexagon-Grid Search (scales 1..4)
        const mhCenterX = bestX;
        const mhCenterY = bestY;
        for (let scale: i32 = 1; scale <= 4; scale++) {
          for (let k: i32 = 0; k < 16; k++) {
            const cx = mhCenterX + MHEX16_DX[k] * scale;
            const cy = mhCenterY + MHEX16_DY[k] * scale;
            if (cx < -SEARCH_RANGE || cx > SEARCH_RANGE || cy < -SEARCH_RANGE || cy > SEARCH_RANGE) {
              continue;
            }
            const c = evalIntMv(curPtr, refIdx, baseX, baseY, cx, cy, pmv.mvx, pmv.mvy, lambdaQ);
            stats.searchPoints++;
            if (c < bestCost) {
              bestCost = c;
              bestX = cx;
              bestY = cy;
            }
          }
        }
      }

      // Stage 4a: Extended Hexagon-based Search (if not skipped straight to sub-pel)
      if (exitAction != 2) {
        for (let iter: i32 = 0; iter < 6; iter++) {
          let improved = false;
          const hx = bestX;
          const hy = bestY;
          for (let k: i32 = 0; k < 6; k++) {
            const cx = hx + HEX6_DX[k];
            const cy = hy + HEX6_DY[k];
            if (cx < -SEARCH_RANGE || cx > SEARCH_RANGE || cy < -SEARCH_RANGE || cy > SEARCH_RANGE) {
              continue;
            }
            const c = evalIntMv(curPtr, refIdx, baseX, baseY, cx, cy, pmv.mvx, pmv.mvy, lambdaQ);
            stats.searchPoints++;
            if (c < bestCost) {
              bestCost = c;
              bestX = cx;
              bestY = cy;
              improved = true;
            }
          }
          if (!improved) break;
        }

        // Stage 4b: Small Diamond (4-point radius-1) final integer convergence
        for (let iter: i32 = 0; iter < 4; iter++) {
          let improved = false;
          const dx0 = bestX;
          const dy0 = bestY;
          for (let k: i32 = 0; k < 4; k++) {
            const cx = dx0 + DIA4_DX[k];
            const cy = dy0 + DIA4_DY[k];
            if (cx < -SEARCH_RANGE || cx > SEARCH_RANGE || cy < -SEARCH_RANGE || cy > SEARCH_RANGE) {
              continue;
            }
            const c = evalIntMv(curPtr, refIdx, baseX, baseY, cx, cy, pmv.mvx, pmv.mvy, lambdaQ);
            stats.searchPoints++;
            if (c < bestCost) {
              bestCost = c;
              bestX = cx;
              bestY = cy;
              improved = true;
            }
          }
          if (!improved) break;
        }
      }

      // Periodically verify UMHexagonS closeness to exhaustive full search (1 in 12 MBs)
      if (mbIdx % 12 == 0) {
        let fsBest: i32 = 0x7fffffff;
        for (let fy: i32 = -SEARCH_RANGE; fy <= SEARCH_RANGE; fy += 2) {
          for (let fx: i32 = -SEARCH_RANGE; fx <= SEARCH_RANGE; fx += 2) {
            const c = evalIntMv(curPtr, refIdx, baseX, baseY, fx, fy, pmv.mvx, pmv.mvy, lambdaQ);
            if (c < fsBest) fsBest = c;
          }
        }
        stats.fullSearchDiffSum += <i64>(bestCost - fsBest);
      }

      // Store integer MV in spatial predictor map & co-located bank
      storeMbMv(mbIdx, bestX, bestY, bestCost, bestCost);
      umhStoreColocMv(mbIdx, bestX, bestY, bestCost);

      // Sub-pel 6-tap Wiener half-pel & quarter-pel SATD refinement
      refineSubPel(curPtr, refIdx, baseX, baseY, bestX, bestY, pmv, lambdaQ, subOut);

      // Compute final residual SSE over 16x16 predicted block in PRED16_PTR
      const sse = writeResidualAndSse(curPtr, PRED16_PTR, 16);
      stats.totalCost += <i64>subOut.bestCost;
      stats.totalSse += sse;
    }
  }
}
