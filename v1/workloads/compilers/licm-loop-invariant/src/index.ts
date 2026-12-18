import {
  OP_PHI,
  numBlocks,
  numInsts,
  getOp,
  getInstBlk,
  getLhs,
  getRhs,
  getImm,
  getDefInst,
  getBlkInstCnt,
  getBlkInst,
} from "./ir";
import { computeDominators, dominates, getIdom } from "./dom";
import { detectLoopsAndInsertPreheaders, numLoops, getLoopDepth, getLoopPreheader } from "./loops";
import { runLicm, totalHoisted, totalBlockedUnsafe, totalInvariantDetected } from "./licm";
import { buildLoopProgram } from "./corpus";

@inline function fnv64(h: u64, v: u64): u64 {
  return (h ^ v) * 1099511628211;
}

function verifySsaDominance(): u64 {
  for (let i: i32 = 0; i < numInsts; i++) {
    const op: i32 = getOp(i);
    if (op == OP_PHI) continue;
    const blk: i32 = getInstBlk(i);
    const l: i32 = getLhs(i);
    if (l >= 0) {
      const d1: i32 = getDefInst(l);
      if (d1 >= 0 && !dominates(getInstBlk(d1), blk)) {
        return (<u64>1 << 48) | (<u64><u32>op << 32) | (<u64><u32>blk << 16) | <u64><u32>getInstBlk(d1);
      }
    }
    const r: i32 = getRhs(i);
    if (r >= 0) {
      const d2: i32 = getDefInst(r);
      if (d2 >= 0 && !dominates(getInstBlk(d2), blk)) {
        return (<u64>2 << 48) | (<u64><u32>op << 32) | (<u64><u32>blk << 16) | <u64><u32>getInstBlk(d2);
      }
    }
  }
  return 0;
}

export function benchmark(): u64 {
  let h: u64 = 14695981039346656037;

  for (let k: i32 = 0; k < 12; k++) {
    const stages: i32 = 8 + (k % 5) * 2;
    const seed: u64 = 0x9e3779b97f4a7c15 ^ (<u64>(k + 1) * 0xbf58476d1ce4e5b9);

    buildLoopProgram(stages, seed);
    computeDominators();
    detectLoopsAndInsertPreheaders();
    runLicm();

    const domErr: u64 = verifySsaDominance();
    if (domErr != 0) return domErr;
    if (totalHoisted == 0) return 0xDEAD0002;

    h = fnv64(h, <u64><u32>numBlocks);
    h = fnv64(h, <u64><u32>numLoops);
    h = fnv64(h, <u64><u32>totalHoisted);
    h = fnv64(h, <u64><u32>totalBlockedUnsafe);
    h = fnv64(h, <u64><u32>totalInvariantDetected);

    for (let l: i32 = 0; l < numLoops; l++) {
      h = fnv64(h, <u64><u32>getLoopDepth(l));
      const ph: i32 = getLoopPreheader(l);
      if (ph >= 0) {
        h = fnv64(h, <u64><u32>getBlkInstCnt(ph));
      }
    }

    for (let b: i32 = 0; b < numBlocks; b++) {
      h = fnv64(h, <u64><u32>getIdom(b));
      const ic: i32 = getBlkInstCnt(b);
      for (let ii: i32 = 0; ii < ic; ii++) {
        const ins: i32 = getBlkInst(b, ii);
        h = fnv64(h, <u64><u32>getOp(ins));
        h = fnv64(h, <u64><u32>getImm(ins));
      }
    }
  }

  return h;
}
