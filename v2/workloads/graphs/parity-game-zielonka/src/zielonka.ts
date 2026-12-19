import {
  BS_BYTES,
  BS_WORDS,
  bsZero,
  bsCopy,
  bsOr,
  bsAnd,
  bsAndNot,
  bsAny,
  bsIntersects,
  bsTest,
  bsSet,
} from "./simd_bitset";
import {
  gNumV,
  gMaxPrioSeen,
  gPrioBucketsPtr,
  gFwdOffPtr,
  gFwdDstPtr,
  gStrategyPtr,
  getOwner,
} from "./arena";
import { computeAttractor } from "./attractor";

// Recursion workspace: 520 depths * 6 bitsets * 64 bytes = 199,680 bytes
const MAX_DEPTH: i32 = 520;
const FRAME_BYTES: usize = 6 * BS_BYTES; // 384 bytes
const gStackPtr: usize = memory.data(520 * 384);

export let gRecursiveCalls: u64 = 0;
export let gSingleParityPrunes: u64 = 0;

export function resetZielonkaStats(): void {
  gRecursiveCalls = 0;
  gSingleParityPrunes = 0;
}

function assignFallbackStrategy(subMask: usize, player: i32): void {
  for (let w: i32 = 0; w < BS_WORDS; w++) {
    let rem = load<u64>(subMask + (<usize>w << 3));
    const base = w << 6;
    while (rem != 0) {
      const bit = <i32>ctz<u64>(rem);
      const v = base + bit;
      rem &= rem - 1;
      if (getOwner(v) != player) continue;
      const curStrat = load<i32>(gStrategyPtr + (<usize>v << 2));
      if (curStrat >= 0 && bsTest(subMask, curStrat)) continue;
      const fLo = load<i32>(gFwdOffPtr + (<usize>v << 2));
      const fHi = load<i32>(gFwdOffPtr + (<usize>(v + 1) << 2));
      for (let ei: i32 = fLo; ei < fHi; ei++) {
        const succ = load<i32>(gFwdDstPtr + (<usize>ei << 2));
        if (bsTest(subMask, succ)) {
          store<i32>(gStrategyPtr + (<usize>v << 2), succ);
          break;
        }
      }
    }
  }
}

// Frame layout at depth d:
// +0*64: uSet / A
// +1*64: subNext (G' or G'')
// +2*64: subW0 (W0' or W0'')
// +3*64: subW1 (W1' or W1'')
// +4*64: B (attractor of W_beta')
// +5*64: savedA (keep A or scratch)
function solveRec(depth: i32, subMask: usize, outW0: usize, outW1: usize): void {
  gRecursiveCalls++;
  if (!bsAny(subMask) || depth >= MAX_DEPTH) {
    bsZero(outW0);
    bsZero(outW1);
    return;
  }

  // Scan priority-partitioned buckets from highest priority down
  let maxPrio: i32 = -1;
  let hasEven: bool = false;
  let hasOdd: bool = false;
  for (let p: i32 = gMaxPrioSeen; p >= 0; p--) {
    const bucket = gPrioBucketsPtr + <usize>p * BS_BYTES;
    if (bsIntersects(subMask, bucket)) {
      if (maxPrio < 0) maxPrio = p;
      if ((p & 1) == 0) hasEven = true;
      else hasOdd = true;
    }
  }

  if (maxPrio < 0) {
    bsZero(outW0);
    bsZero(outW1);
    return;
  }

  // Single-parity fast-path: if all vertices in subMask share the same parity,
  // that player wins the entire subgame immediately.
  if (!hasEven || !hasOdd) {
    gSingleParityPrunes++;
    if (hasEven) {
      bsCopy(outW0, subMask);
      bsZero(outW1);
      assignFallbackStrategy(subMask, 0);
    } else {
      bsZero(outW0);
      bsCopy(outW1, subMask);
      assignFallbackStrategy(subMask, 1);
    }
    return;
  }

  const alpha: i32 = maxPrio & 1;
  const beta: i32 = 1 - alpha;

  const frame = gStackPtr + <usize>depth * FRAME_BYTES;
  const uSet = frame;
  const subNext = frame + BS_BYTES;
  const subW0 = frame + 2 * BS_BYTES;
  const subW1 = frame + 3 * BS_BYTES;
  const bSet = frame + 4 * BS_BYTES;
  const aSet = frame + 5 * BS_BYTES;

  // U = subMask \cap PrioBucket[maxPrio]
  bsAnd(uSet, subMask, gPrioBucketsPtr + <usize>maxPrio * BS_BYTES);

  // A = Attr_alpha(subMask, U)
  computeAttractor(subMask, alpha, uSet, aSet);

  // G' = subMask \ A
  bsAndNot(subNext, subMask, aSet);

  // (W0', W1') = Zielonka(G')
  solveRec(depth + 1, subNext, subW0, subW1);

  const wBetaPrime = (beta == 0) ? subW0 : subW1;
  if (!bsAny(wBetaPrime)) {
    // Player alpha wins the entire subgame
    if (alpha == 0) {
      bsCopy(outW0, subMask);
      bsZero(outW1);
    } else {
      bsZero(outW0);
      bsCopy(outW1, subMask);
    }
    assignFallbackStrategy(uSet, alpha);
    return;
  }

  // B = Attr_beta(subMask, W_beta')
  computeAttractor(subMask, beta, wBetaPrime, bSet);

  // G'' = subMask \ B
  bsAndNot(subNext, subMask, bSet);

  // (W0'', W1'') = Zielonka(G'')
  solveRec(depth + 1, subNext, subW0, subW1);

  if (alpha == 0) {
    bsCopy(outW0, subW0);
    bsOr(outW1, subW1, bSet);
  } else {
    bsOr(outW0, subW0, bSet);
    bsCopy(outW1, subW1);
  }
}

export function solveParityGame(outW0: usize, outW1: usize): void {
  const fullMask = memory.data(64);
  bsZero(fullMask);
  for (let v: i32 = 0; v < gNumV; v++) {
    bsSet(fullMask, v);
  }
  solveRec(0, fullMask, outW0, outW1);
}
