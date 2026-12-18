import {
  MAX_INSTS,
  OP_CONST,
  OP_ADD,
  OP_SUB,
  OP_MUL,
  OP_XOR,
  OP_SHL,
  OP_CMP_LT,
  OP_DIV,
  OP_LOAD,
  numBlocks,
  numInsts,
  getBlkInstCnt,
  getBlkInst,
  getOp,
  getInstBlk,
  getLhs,
  getRhs,
  getDefInst,
  insertBeforeTerm,
  removeInstFromBlock,
} from "./ir";
import { dominates } from "./dom";
import {
  numLoops,
  loopContains,
  getLoopPreheader,
  getLoopHasStore,
  getLoopExitCnt,
  getLoopExit,
  sortLoopsInnermostFirst,
  getSortedLoop,
} from "./loops";

const INV_PTR: usize = memory.data(MAX_INSTS);
const HOIST_Q_PTR: usize = memory.data(MAX_INSTS * 4);

export let totalHoisted: i32 = 0;
export let totalBlockedUnsafe: i32 = 0;
export let totalInvariantDetected: i32 = 0;

function isSafePureOp(op: i32): bool {
  return op == OP_CONST || op == OP_ADD || op == OP_SUB || op == OP_MUL ||
         op == OP_XOR || op == OP_SHL || op == OP_CMP_LT;
}

function isOperandInvariant(loopId: i32, val: i32): bool {
  if (val < 0) return true;
  const defI: i32 = getDefInst(val);
  if (defI < 0) return true;
  if (!loopContains(loopId, getInstBlk(defI))) return true;
  return load<u8>(INV_PTR + <usize>defI) != 0;
}

function dominatesAllExits(loopId: i32, blk: i32): bool {
  const ec: i32 = getLoopExitCnt(loopId);
  if (ec == 0) return false;
  for (let i: i32 = 0; i < ec; i++) {
    if (!dominates(blk, getLoopExit(loopId, i))) return false;
  }
  return true;
}

export function runLicm(): void {
  totalHoisted = 0;
  totalBlockedUnsafe = 0;
  totalInvariantDetected = 0;

  sortLoopsInnermostFirst();

  for (let li: i32 = 0; li < numLoops; li++) {
    const loopId: i32 = getSortedLoop(li);
    const ph: i32 = getLoopPreheader(loopId);
    if (ph < 0) continue;

    const hasStore: bool = getLoopHasStore(loopId);

    for (let i: i32 = 0; i < numInsts; i++) {
      store<u8>(INV_PTR + <usize>i, 0);
    }

    // Fixed-point loop-invariant discovery in SSA order
    let hoistLen: i32 = 0;
    let changed: bool = true;
    while (changed) {
      changed = false;
      for (let b: i32 = 0; b < numBlocks; b++) {
        if (!loopContains(loopId, b)) continue;
        const ic: i32 = getBlkInstCnt(b);
        for (let ii: i32 = 0; ii < ic; ii++) {
          const ins: i32 = getBlkInst(b, ii);
          if (load<u8>(INV_PTR + <usize>ins) != 0) continue;

          const op: i32 = getOp(ins);
          let eligible: bool = false;
          if (isSafePureOp(op)) {
            eligible = true;
          } else if (op == OP_LOAD) {
            if (!hasStore) {
              eligible = true;
            } else {
              // Track memory-alias blocked invariant load candidate
              if (isOperandInvariant(loopId, getLhs(ins))) {
                totalBlockedUnsafe++;
              }
            }
          } else if (op == OP_DIV) {
            // Potentially trapping OP_DIV requires dominating all loop exits
            if (isOperandInvariant(loopId, getLhs(ins)) && isOperandInvariant(loopId, getRhs(ins))) {
              if (dominatesAllExits(loopId, b)) {
                eligible = true;
              } else {
                totalBlockedUnsafe++;
              }
            }
          }

          if (!eligible) continue;

          if (isOperandInvariant(loopId, getLhs(ins)) && isOperandInvariant(loopId, getRhs(ins))) {
            store<u8>(INV_PTR + <usize>ins, 1);
            store<i32>(HOIST_Q_PTR + <usize>(hoistLen << 2), ins);
            hoistLen++;
            totalInvariantDetected++;
            changed = true;
          }
        }
      }
    }

    // Hoist invariant instructions in discovery order into the preheader
    for (let k: i32 = 0; k < hoistLen; k++) {
      const ins: i32 = load<i32>(HOIST_Q_PTR + <usize>(k << 2));
      const oldBlk: i32 = getInstBlk(ins);
      if (oldBlk == ph) continue;
      removeInstFromBlock(oldBlk, ins);
      insertBeforeTerm(ph, ins);
      totalHoisted++;
    }
  }
}
