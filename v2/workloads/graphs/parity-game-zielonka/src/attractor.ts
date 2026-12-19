import {
  BS_WORDS,
  bsZero,
  bsCopy,
  bsTest,
  bsSet,
} from "./simd_bitset";
import {
  gNumV,
  gFwdOffPtr,
  gFwdDstPtr,
  gRevOffPtr,
  gRevDstPtr,
  gStrategyPtr,
  getOwner,
} from "./arena";

// Scratch buffers for monotone backward attractor fixpoint
const gQueuePtr: usize = memory.data(2048);     // i32[512]
const gRemEscapePtr: usize = memory.data(2048); // i32[512]

export let gAttractorCalls: u64 = 0;
export let gAttractorPops: u64 = 0;

export function resetAttractorStats(): void {
  gAttractorCalls = 0;
  gAttractorPops = 0;
}

// Compute monotone attractor Attr_player(subMask, targetMask) into outAttrMask.
// Updates winning strategy[v] for vertices newly attracted into outAttrMask.
export function computeAttractor(
  subMask: usize,
  player: i32,
  targetMask: usize,
  outAttrMask: usize
): void {
  gAttractorCalls++;
  bsCopy(outAttrMask, targetMask);

  let qHead: i32 = 0;
  let qTail: i32 = 0;

  // Initialize escape degree for active opponent vertices in subMask \ targetMask,
  // and seed queue with targetMask vertices.
  for (let w: i32 = 0; w < BS_WORDS; w++) {
    const subWord = load<u64>(subMask + (<usize>w << 3));
    if (subWord == 0) continue;
    let rem = subWord;
    const base = w << 6;
    while (rem != 0) {
      const bit = <i32>ctz<u64>(rem);
      const v = base + bit;
      rem &= rem - 1;

      if (bsTest(targetMask, v)) {
        store<i32>(gQueuePtr + (<usize>qTail << 2), v);
        qTail++;
        store<i32>(gRemEscapePtr + (<usize>v << 2), 0);
      } else if (getOwner(v) != player) {
        // Count outgoing edges staying inside subMask
        const fLo = load<i32>(gFwdOffPtr + (<usize>v << 2));
        const fHi = load<i32>(gFwdOffPtr + (<usize>(v + 1) << 2));
        let deg: i32 = 0;
        for (let ei: i32 = fLo; ei < fHi; ei++) {
          const succ = load<i32>(gFwdDstPtr + (<usize>ei << 2));
          if (bsTest(subMask, succ)) deg++;
        }
        store<i32>(gRemEscapePtr + (<usize>v << 2), deg);
      } else {
        store<i32>(gRemEscapePtr + (<usize>v << 2), 1);
      }
    }
  }

  // Monotone fixpoint BFS along reverse edges
  while (qHead < qTail) {
    const u = load<i32>(gQueuePtr + (<usize>qHead << 2));
    qHead++;
    gAttractorPops++;

    const rLo = load<i32>(gRevOffPtr + (<usize>u << 2));
    const rHi = load<i32>(gRevOffPtr + (<usize>(u + 1) << 2));
    for (let ei: i32 = rLo; ei < rHi; ei++) {
      const pred = load<i32>(gRevDstPtr + (<usize>ei << 2));
      if (!bsTest(subMask, pred) || bsTest(outAttrMask, pred)) continue;

      if (getOwner(pred) == player) {
        bsSet(outAttrMask, pred);
        store<i32>(gStrategyPtr + (<usize>pred << 2), u);
        store<i32>(gQueuePtr + (<usize>qTail << 2), pred);
        qTail++;
      } else {
        const escOff = gRemEscapePtr + (<usize>pred << 2);
        const remEsc = load<i32>(escOff) - 1;
        store<i32>(escOff, remEsc);
        if (remEsc == 0) {
          bsSet(outAttrMask, pred);
          store<i32>(gStrategyPtr + (<usize>pred << 2), u);
          store<i32>(gQueuePtr + (<usize>qTail << 2), pred);
          qTail++;
        }
      }
    }
  }
}

// Verify that W0 and W1 partition all vertices and are closed under winning strategies
export function verifyWinningPartition(w0: usize, w1: usize): bool {
  for (let v: i32 = 0; v < gNumV; v++) {
    const in0 = bsTest(w0, v);
    const in1 = bsTest(w1, v);
    if (in0 == in1) return false;

    const mySet = in0 ? w0 : w1;
    const myPlayer = in0 ? 0 : 1;
    const fLo = load<i32>(gFwdOffPtr + (<usize>v << 2));
    const fHi = load<i32>(gFwdOffPtr + (<usize>(v + 1) << 2));

    if (getOwner(v) == myPlayer) {
      let hasStay: bool = false;
      const chosen = load<i32>(gStrategyPtr + (<usize>v << 2));
      for (let ei: i32 = fLo; ei < fHi; ei++) {
        const succ = load<i32>(gFwdDstPtr + (<usize>ei << 2));
        if (succ == chosen && bsTest(mySet, succ)) {
          hasStay = true;
          break;
        }
      }
      if (!hasStay) {
        // Fallback check: at least one valid successor in mySet
        for (let ei: i32 = fLo; ei < fHi; ei++) {
          const succ = load<i32>(gFwdDstPtr + (<usize>ei << 2));
          if (bsTest(mySet, succ)) {
            hasStay = true;
            break;
          }
        }
      }
      if (!hasStay) return false;
    } else {
      for (let ei: i32 = fLo; ei < fHi; ei++) {
        const succ = load<i32>(gFwdDstPtr + (<usize>ei << 2));
        if (!bsTest(mySet, succ)) return false;
      }
    }
  }
  return true;
}

export function clearEmptySet(dst: usize): void {
  bsZero(dst);
}
