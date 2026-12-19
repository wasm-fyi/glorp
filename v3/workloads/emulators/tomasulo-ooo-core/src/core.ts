// 4-Wide Superscalar Tomasulo Out-of-Order Core Pipeline
import {
  OP_NOP,
  OP_LW,
  OP_SW,
  OP_JAL,
  OP_HALT,
  FU_ALU,
  FU_MUL,
  FU_MEM,
  decOp,
  decRd,
  decRs1,
  decRs2,
  decImm,
  opHasRd,
  opUsesRs1,
  opUsesRs2,
  opIsBranch,
  opFuClass,
  opLatency,
  evalAlu,
  evalBranchTaken,
} from "./isa";

import {
  ROB_SIZE,
  ROB_MASK,
  RS_SIZE,
  LQ_SIZE,
  SQ_SIZE,
  BHT_SIZE,
  BTB_SIZE,
  CDB_WIDTH,
  FETCH_WIDTH,
  COMMIT_WIDTH,
  IMEM_WORDS,
  DMEM_WORDS,
  arfPtr,
  ratPtr,
  ratSnapPtr,
  robValidPtr,
  robReadyPtr,
  robOpPtr,
  robDestPtr,
  robValPtr,
  robPcPtr,
  robAgePtr,
  robPredTakenPtr,
  robPredTargetPtr,
  robActTakenPtr,
  robActTargetPtr,
  robLsqIdxPtr,
  robMispredPtr,
  rsBusyPtr,
  rsIssuedPtr,
  rsOpPtr,
  rsRobPtr,
  rsAgePtr,
  rsQjPtr,
  rsQkPtr,
  rsVjPtr,
  rsVkPtr,
  rsImmPtr,
  rsPcPtr,
  rsLatPtr,
  rsLsqPtr,
  lqValidPtr,
  lqRobPtr,
  lqAgePtr,
  lqAddrValidPtr,
  lqAddrPtr,
  lqDonePtr,
  lqWaitLatPtr,
  lqValPtr,
  sqValidPtr,
  sqRobPtr,
  sqAgePtr,
  sqAddrValidPtr,
  sqAddrPtr,
  sqDataValidPtr,
  sqDataPtr,
  bhtPtr,
  btbTagPtr,
  btbTargetPtr,
  cdbRobPtr,
  cdbValPtr,
  imemPtr,
  dmemPtr,
  fetchPc,
  robHead,
  robTail,
  robCount,
  nextAge,
  halted,
  fetchStalledHalt,
  statCycles,
  statRetired,
  statMispredicts,
  statBranches,
  statFwdHits,
  statCdbBroadcasts,
  statRobStalls,
  statRsStalls,
} from "./state";

import {
  simdCdbWakeup,
  simdSquashByAge,
  simdRestoreRatFromSnapshot,
  simdBhtNextState,
} from "./simd_cam";

@inline function ld32(base: usize, idx: i32): i32 {
  return load<i32>(base + (<usize>idx << 2));
}

@inline function st32(base: usize, idx: i32, val: i32): void {
  store<i32>(base + (<usize>idx << 2), val);
}

// Allocate a free RS slot within the partition for functional unit class
function allocRsSlot(fuClass: i32): i32 {
  let lo: i32 = 0;
  let hi: i32 = 16;
  if (fuClass == FU_MUL) {
    lo = 16;
    hi = 24;
  } else if (fuClass == FU_MEM) {
    lo = 24;
    hi = 32;
  }
  for (let i = lo; i < hi; i++) {
    if (ld32(rsBusyPtr, i) == 0) return i;
  }
  return -1;
}

function allocLqSlot(): i32 {
  for (let i = 0; i < LQ_SIZE; i++) {
    if (ld32(lqValidPtr, i) == 0) return i;
  }
  return -1;
}

function allocSqSlot(): i32 {
  for (let i = 0; i < SQ_SIZE; i++) {
    if (ld32(sqValidPtr, i) == 0) return i;
  }
  return -1;
}

// Speculative out-of-order branch misprediction recovery:
// Flushes all ROB/RS/LQ/SQ entries younger than the mispredicted branch,
// restores RAT from the branch's ROB checkpoint, and redirects fetchPc.
function recoverMisprediction(branchRobIdx: i32, branchAge: i32, correctPc: i32): void {
  // Squash younger RS, LQ, SQ, and ROB entries using Relaxed SIMD CAM masking
  simdSquashByAge(rsBusyPtr, rsAgePtr, RS_SIZE, branchAge);
  simdSquashByAge(lqValidPtr, lqAgePtr, LQ_SIZE, branchAge);
  simdSquashByAge(sqValidPtr, sqAgePtr, SQ_SIZE, branchAge);
  const squashedRob = simdSquashByAge(robValidPtr, robAgePtr, ROB_SIZE, branchAge);

  // Rewind robTail and robCount to right after branchRobIdx
  robTail = (branchRobIdx + 1) & ROB_MASK;
  robCount -= squashedRob;
  if (robCount < 0) robCount = 0;

  // Restore RAT from the branch's saved snapshot (sanitizing already-committed tags)
  const snapOff = ratSnapPtr + (<usize>branchRobIdx << 7); // 32 * 4 = 128 bytes
  simdRestoreRatFromSnapshot(snapOff, branchAge);

  // Clear issued flag on any squashed RS slots
  for (let i = 0; i < RS_SIZE; i++) {
    if (ld32(rsBusyPtr, i) == 0) {
      st32(rsIssuedPtr, i, 0);
    }
  }

  fetchPc = correctPc;
  fetchStalledHalt = false;
  statMispredicts++;
}

// Stage 6: In-Order ROB Commit (up to 4 instructions per cycle)
function stageCommit(): void {
  for (let c = 0; c < COMMIT_WIDTH; c++) {
    if (robCount == 0) break;
    const h = robHead;
    if (ld32(robValidPtr, h) == 0) break;
    if (ld32(robReadyPtr, h) == 0) break;

    const op = <u32>ld32(robOpPtr, h);
    const rd = ld32(robDestPtr, h);
    const val = ld32(robValPtr, h);
    const pc = ld32(robPcPtr, h);
    const lsqIdx = ld32(robLsqIdxPtr, h);

    if (op == OP_HALT) {
      st32(robValidPtr, h, 0);
      robHead = (h + 1) & ROB_MASK;
      robCount--;
      statRetired++;
      halted = true;
      break;
    }

    // Commit store to L1 Data Memory strictly in program order!
    if (op == OP_SW && lsqIdx >= 0) {
      const addr = ld32(sqAddrPtr, lsqIdx) & (DMEM_WORDS - 1);
      const data = ld32(sqDataPtr, lsqIdx);
      st32(dmemPtr, addr, data);
      st32(sqValidPtr, lsqIdx, 0);
    } else if (op == OP_LW && lsqIdx >= 0) {
      st32(lqValidPtr, lsqIdx, 0);
    }

    // Commit architectural destination register and release RAT mapping if still ours
    if (opHasRd(op) && rd > 0) {
      st32(arfPtr, rd, val);
      if (ld32(ratPtr, rd) == h) {
        st32(ratPtr, rd, -1);
      }
    }

    // Update branch predictor (BHT + BTB) at commit
    if (opIsBranch(op)) {
      const actTaken = ld32(robActTakenPtr, h) != 0;
      const actTarget = ld32(robActTargetPtr, h);
      const bhtIdx = pc & (BHT_SIZE - 1);
      const oldState = load<u8>(bhtPtr + <usize>bhtIdx);
      const newState = simdBhtNextState(oldState, actTaken);
      store<u8>(bhtPtr + <usize>bhtIdx, newState);
      if (actTaken) {
        const btbIdx = pc & (BTB_SIZE - 1);
        st32(btbTagPtr, btbIdx, pc);
        st32(btbTargetPtr, btbIdx, actTarget);
      }
      statBranches++;
    }

    st32(robValidPtr, h, 0);
    st32(robReadyPtr, h, 0);
    robHead = (h + 1) & ROB_MASK;
    robCount--;
    statRetired++;
  }
}

// Stage 5: Execute, LSQ Disambiguation/Forwarding, and 4-wide CDB Writeback
function stageExecuteAndWriteback(): void {
  let cdbCount: i32 = 0;

  // Track oldest mispredicted branch resolved this cycle
  let mispredRob: i32 = -1;
  let mispredAge: i32 = 0x7FFFFFFF;
  let mispredTarget: i32 = 0;

  // 1) Advance multi-cycle executing RS entries
  for (let i = 0; i < RS_SIZE; i++) {
    if (ld32(rsBusyPtr, i) == 0 || ld32(rsIssuedPtr, i) == 0) continue;

    let lat = ld32(rsLatPtr, i);
    if (lat > 1) {
      st32(rsLatPtr, i, lat - 1);
      continue;
    }

    const op = <u32>ld32(rsOpPtr, i);
    const robIdx = ld32(rsRobPtr, i);
    const vj = ld32(rsVjPtr, i);
    const vk = ld32(rsVkPtr, i);
    const imm = ld32(rsImmPtr, i);
    const pc = ld32(rsPcPtr, i);
    const lsqIdx = ld32(rsLsqPtr, i);

    if (op == OP_LW) {
      // AGU completed effective address for Load
      const addr = (vj + imm) & (DMEM_WORDS - 1);
      st32(lqAddrPtr, lsqIdx, addr);
      st32(lqAddrValidPtr, lsqIdx, 1);
      // Free AGU RS slot; load now completes via LQ disambiguation below
      st32(rsBusyPtr, i, 0);
      st32(rsIssuedPtr, i, 0);
    } else if (op == OP_SW) {
      // AGU completed effective address + store data ready
      const addr = (vj + imm) & (DMEM_WORDS - 1);
      st32(sqAddrPtr, lsqIdx, addr);
      st32(sqAddrValidPtr, lsqIdx, 1);
      st32(sqDataPtr, lsqIdx, vk);
      st32(sqDataValidPtr, lsqIdx, 1);
      // Store is ready to commit when it reaches ROB head
      st32(robReadyPtr, robIdx, 1);
      st32(rsBusyPtr, i, 0);
      st32(rsIssuedPtr, i, 0);
    } else if (opIsBranch(op)) {
      const taken = evalBranchTaken(op, vj, vk);
      const target = op == OP_JAL ? imm : (taken ? pc + imm : pc + 1);
      st32(robActTakenPtr, robIdx, taken ? 1 : 0);
      st32(robActTargetPtr, robIdx, target);

      const predTaken = ld32(robPredTakenPtr, robIdx) != 0;
      const predTarget = ld32(robPredTargetPtr, robIdx);
      const mispred = (taken != predTaken) || (taken && target != predTarget);
      if (mispred) {
        const bAge = ld32(robAgePtr, robIdx);
        st32(robMispredPtr, robIdx, 1);
        if (bAge < mispredAge) {
          mispredAge = bAge;
          mispredRob = robIdx;
          mispredTarget = target;
        }
      }

      if (op == OP_JAL) {
        if (cdbCount < CDB_WIDTH) {
          st32(cdbRobPtr, cdbCount, robIdx);
          st32(cdbValPtr, cdbCount, pc + 1);
          cdbCount++;
          st32(rsBusyPtr, i, 0);
          st32(rsIssuedPtr, i, 0);
        }
      } else {
        st32(robReadyPtr, robIdx, 1);
        st32(rsBusyPtr, i, 0);
        st32(rsIssuedPtr, i, 0);
      }
    } else {
      // Standard ALU / MUL / DIV result needs a CDB slot
      if (cdbCount < CDB_WIDTH) {
        const res = evalAlu(op, vj, vk, imm, pc);
        st32(cdbRobPtr, cdbCount, robIdx);
        st32(cdbValPtr, cdbCount, res);
        cdbCount++;
        st32(rsBusyPtr, i, 0);
        st32(rsIssuedPtr, i, 0);
      }
    }
  }

  // 2) LSQ Load Disambiguation & Store-to-Load Forwarding
  for (let l = 0; l < LQ_SIZE; l++) {
    if (ld32(lqValidPtr, l) == 0 || ld32(lqAddrValidPtr, l) == 0 || ld32(lqDonePtr, l) != 0) {
      continue;
    }

    const waitLat = ld32(lqWaitLatPtr, l);
    if (waitLat > 0) {
      if (waitLat == 1) {
        // Ready to broadcast load result on CDB
        if (cdbCount < CDB_WIDTH) {
          const lRob = ld32(lqRobPtr, l);
          const lVal = ld32(lqValPtr, l);
          st32(cdbRobPtr, cdbCount, lRob);
          st32(cdbValPtr, cdbCount, lVal);
          cdbCount++;
          st32(lqDonePtr, l, 1);
          st32(lqWaitLatPtr, l, 0);
        }
      } else {
        st32(lqWaitLatPtr, l, waitLat - 1);
      }
      continue;
    }

    // Disambiguate against all older valid Store Queue entries
    const lAge = ld32(lqAgePtr, l);
    const lAddr = ld32(lqAddrPtr, l);
    let blocked: bool = false;
    let bestSq: i32 = -1;
    let bestSqAge: i32 = -1;

    for (let s = 0; s < SQ_SIZE; s++) {
      if (ld32(sqValidPtr, s) == 0) continue;
      const sAge = ld32(sqAgePtr, s);
      if (sAge >= lAge) continue; // younger store, ignore

      if (ld32(sqAddrValidPtr, s) == 0) {
        // Older store address unknown: conservative memory disambiguation stall
        blocked = true;
        break;
      }
      if (ld32(sqAddrPtr, s) == lAddr && sAge > bestSqAge) {
        bestSqAge = sAge;
        bestSq = s;
      }
    }

    if (blocked) continue;

    if (bestSq >= 0) {
      // Found youngest older store to the exact same address!
      if (ld32(sqDataValidPtr, bestSq) != 0) {
        const fwdVal = ld32(sqDataPtr, bestSq);
        st32(lqValPtr, l, fwdVal);
        st32(lqWaitLatPtr, l, 1); // 1-cycle store-to-load forwarding latency
        statFwdHits++;
      }
      // else wait for older store data
    } else {
      // No matching older store: read L1 Data Memory (2-cycle L1 hit latency)
      const memVal = ld32(dmemPtr, lAddr & (DMEM_WORDS - 1));
      st32(lqValPtr, l, memVal);
      st32(lqWaitLatPtr, l, 2);
    }
  }

  // 3) Broadcast CDB completions via Relaxed SIMD CAM wakeup
  for (let b = 0; b < cdbCount; b++) {
    const tag = ld32(cdbRobPtr, b);
    const val = ld32(cdbValPtr, b);
    if (ld32(robValidPtr, tag) != 0) {
      st32(robValPtr, tag, val);
      st32(robReadyPtr, tag, 1);
      simdCdbWakeup(tag, val);
      statCdbBroadcasts++;
    }
  }

  // 4) Perform out-of-order speculative recovery if a branch mispredicted
  if (mispredRob >= 0 && ld32(robValidPtr, mispredRob) != 0) {
    recoverMisprediction(mispredRob, mispredAge, mispredTarget);
  }
}

// Stage 4: Oldest-First Age-Ordered Select & Issue (2 ALU + 1 MUL/DIV + 1 AGU/MEM)
function selectOldestReady(lo: i32, hi: i32): i32 {
  let bestIdx: i32 = -1;
  let bestAge: i32 = 0x7FFFFFFF;
  for (let i = lo; i < hi; i++) {
    if (ld32(rsBusyPtr, i) != 0 && ld32(rsIssuedPtr, i) == 0) {
      if (ld32(rsQjPtr, i) == -1 && ld32(rsQkPtr, i) == -1) {
        const age = ld32(rsAgePtr, i);
        if (age < bestAge) {
          bestAge = age;
          bestIdx = i;
        }
      }
    }
  }
  return bestIdx;
}

function stageIssue(): void {
  // 2 ALU pipes (RS 0..15)
  for (let p = 0; p < 2; p++) {
    const idx = selectOldestReady(0, 16);
    if (idx >= 0) st32(rsIssuedPtr, idx, 1);
  }
  // 1 MUL/DIV pipe (RS 16..23)
  const mulIdx = selectOldestReady(16, 24);
  if (mulIdx >= 0) st32(rsIssuedPtr, mulIdx, 1);
  // 1 AGU/MEM pipe (RS 24..31)
  const memIdx = selectOldestReady(24, 32);
  if (memIdx >= 0) st32(rsIssuedPtr, memIdx, 1);
}

// Read source operand through RAT -> ROB bypass or ARF
@inline
function readOperandTag(reg: i32): i32 {
  if (reg == 0) return -1;
  const tag = ld32(ratPtr, reg);
  if (tag < 0) return -1;
  if (ld32(robReadyPtr, tag) != 0) return -1; // already ready in ROB!
  return tag;
}

@inline
function readOperandVal(reg: i32): i32 {
  if (reg == 0) return 0;
  const tag = ld32(ratPtr, reg);
  if (tag < 0) return ld32(arfPtr, reg);
  if (ld32(robReadyPtr, tag) != 0) return ld32(robValPtr, tag);
  return 0;
}

// Stage 1-3: Fetch, Branch Predict, Decode, Rename & Dispatch (up to 4/cycle)
function stageFetchDecodeDispatch(): void {
  if (fetchStalledHalt) return;

  for (let f = 0; f < FETCH_WIDTH; f++) {
    if (fetchPc < 0 || fetchPc >= IMEM_WORDS) break;
    if (robCount >= ROB_SIZE) {
      statRobStalls++;
      break;
    }

    const inst = load<u32>(imemPtr + (<usize>fetchPc << 2));
    const op = decOp(inst);

    if (op == OP_NOP) {
      fetchPc++;
      continue;
    }

    if (op == OP_HALT) {
      const robIdx = robTail;
      const age = nextAge++;
      st32(robValidPtr, robIdx, 1);
      st32(robReadyPtr, robIdx, 1);
      st32(robOpPtr, robIdx, <i32>OP_HALT);
      st32(robDestPtr, robIdx, 0);
      st32(robValPtr, robIdx, 0);
      st32(robPcPtr, robIdx, fetchPc);
      st32(robAgePtr, robIdx, age);
      st32(robLsqIdxPtr, robIdx, -1);
      st32(robMispredPtr, robIdx, 0);
      robTail = (robIdx + 1) & ROB_MASK;
      robCount++;
      fetchStalledHalt = true;
      break;
    }

    // Check Reservation Station & LSQ availability before allocating ROB
    const fuClass = opFuClass(op);
    const rsIdx = allocRsSlot(fuClass);
    if (rsIdx < 0) {
      statRsStalls++;
      break;
    }

    let lsqIdx: i32 = -1;
    if (op == OP_LW) {
      lsqIdx = allocLqSlot();
      if (lsqIdx < 0) {
        statRsStalls++;
        break;
      }
    } else if (op == OP_SW) {
      lsqIdx = allocSqSlot();
      if (lsqIdx < 0) {
        statRsStalls++;
        break;
      }
    }

    const rd = decRd(inst);
    const rs1 = decRs1(inst);
    const rs2 = decRs2(inst);
    const imm = decImm(inst);
    const robIdx = robTail;
    const age = nextAge++;

    // Populate ROB entry
    st32(robValidPtr, robIdx, 1);
    st32(robReadyPtr, robIdx, 0);
    st32(robOpPtr, robIdx, <i32>op);
    st32(robDestPtr, robIdx, opHasRd(op) ? rd : 0);
    st32(robValPtr, robIdx, 0);
    st32(robPcPtr, robIdx, fetchPc);
    st32(robAgePtr, robIdx, age);
    st32(robLsqIdxPtr, robIdx, lsqIdx);
    st32(robMispredPtr, robIdx, 0);

    // Read source operands before updating RAT (handles rd == rs1/rs2 correctly!)
    let qj: i32 = -1;
    let vj: i32 = 0;
    if (opUsesRs1(op)) {
      qj = readOperandTag(rs1);
      vj = readOperandVal(rs1);
    }
    let qk: i32 = -1;
    let vk: i32 = 0;
    if (opUsesRs2(op)) {
      qk = readOperandTag(rs2);
      vk = readOperandVal(rs2);
    }

    // Rename destination register in RAT
    if (opHasRd(op) && rd > 0) {
      st32(ratPtr, rd, robIdx);
    }

    // Snapshot RAT for speculative branch recovery (bulk-memory copy!)
    let predTaken: bool = false;
    let predTarget: i32 = fetchPc + 1;
    if (opIsBranch(op)) {
      const snapOff = ratSnapPtr + (<usize>robIdx << 7);
      memory.copy(snapOff, ratPtr, 128);

      if (op == OP_JAL) {
        predTaken = true;
        predTarget = imm;
      } else {
        const bhtState = load<u8>(bhtPtr + <usize>(fetchPc & (BHT_SIZE - 1)));
        const btbIdx = fetchPc & (BTB_SIZE - 1);
        if (bhtState >= 2) {
          predTaken = true;
          if (ld32(btbTagPtr, btbIdx) == fetchPc) {
            predTarget = ld32(btbTargetPtr, btbIdx);
          } else {
            predTarget = fetchPc + imm;
          }
        }
      }
      st32(robPredTakenPtr, robIdx, predTaken ? 1 : 0);
      st32(robPredTargetPtr, robIdx, predTarget);
    }

    // Populate Reservation Station entry
    st32(rsBusyPtr, rsIdx, 1);
    st32(rsIssuedPtr, rsIdx, 0);
    st32(rsOpPtr, rsIdx, <i32>op);
    st32(rsRobPtr, rsIdx, robIdx);
    st32(rsAgePtr, rsIdx, age);
    st32(rsQjPtr, rsIdx, qj);
    st32(rsQkPtr, rsIdx, qk);
    st32(rsVjPtr, rsIdx, vj);
    st32(rsVkPtr, rsIdx, vk);
    st32(rsImmPtr, rsIdx, imm);
    st32(rsPcPtr, rsIdx, fetchPc);
    st32(rsLatPtr, rsIdx, opLatency(op));
    st32(rsLsqPtr, rsIdx, lsqIdx);

    // Populate LQ / SQ entry
    if (op == OP_LW) {
      st32(lqValidPtr, lsqIdx, 1);
      st32(lqRobPtr, lsqIdx, robIdx);
      st32(lqAgePtr, lsqIdx, age);
      st32(lqAddrValidPtr, lsqIdx, 0);
      st32(lqAddrPtr, lsqIdx, 0);
      st32(lqDonePtr, lsqIdx, 0);
      st32(lqWaitLatPtr, lsqIdx, 0);
      st32(lqValPtr, lsqIdx, 0);
    } else if (op == OP_SW) {
      st32(sqValidPtr, lsqIdx, 1);
      st32(sqRobPtr, lsqIdx, robIdx);
      st32(sqAgePtr, lsqIdx, age);
      st32(sqAddrValidPtr, lsqIdx, 0);
      st32(sqAddrPtr, lsqIdx, 0);
      st32(sqDataValidPtr, lsqIdx, 0);
      st32(sqDataPtr, lsqIdx, 0);
    }

    robTail = (robIdx + 1) & ROB_MASK;
    robCount++;

    if (opIsBranch(op) && predTaken) {
      fetchPc = predTarget;
      break; // taken branch ends fetch group
    } else {
      fetchPc++;
    }
  }
}

export function runCoreUntilHalt(maxCycles: u64): void {
  while (!halted && statCycles < maxCycles) {
    // Execute pipeline stages back-to-front to avoid same-cycle bypass artifacts
    stageCommit();
    if (halted) break;
    stageExecuteAndWriteback();
    stageIssue();
    stageFetchDecodeDispatch();
    statCycles++;
  }
}
